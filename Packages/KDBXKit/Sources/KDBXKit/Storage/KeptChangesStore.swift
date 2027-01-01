// SPDX-License-Identifier: MPL-2.0
import Foundation

/// Keeps the unsaved changes of a vault whose file was changed elsewhere, until they are merged
/// (docs/lots/LOT-044-keep-unsaved.md, #398). A copy is two KDBX files: the vault with its changes, and its base, the last
/// version it has in common with the file. Both are encrypted with the vault's own key before they come here.
///
/// On disk: `<row>/<open>/<copy>/changes/` and `…/base/`, each a `DirectoryBackupStore`. The three names are UUIDs: no path tells
/// the vault's name or its file. A copy counts once its changes are there: they are written last. What is removed is first renamed
/// to `removed-<UUID>`, in one step, so that a removal cut short is finished by the next `sweep` and never half undone.
///
/// The store holds paths, never bytes: what it is given stays the caller's, and what it reads back to check goes before the call
/// returns. Every call blocks, and all but the two that read a copy wait for each other: the app shares one store, and calls it
/// off the main actor.
public final class KeptChangesStore: Sendable {
    /// The changes of one open of a vault.
    public struct KeptChanges: Sendable, Equatable, Identifiable {
        /// The identifier of the open.
        public let id: UUID
        public let row: UUID
        /// The newest first. More than one when a copy could not be read back (the device was locked), or the older one not
        /// removed: the newest that opens is the one to use.
        public let copies: [KeptCopy]
    }

    /// One copy: where it is, not what it holds.
    public struct KeptCopy: Sendable, Equatable, Identifiable {
        public var id: String { changes.id }
        public var created: Date { changes.created }
        let folder: URL
        let changes: VaultBackup
    }

    public let directory: URL
    private let makeFiles: @Sendable (URL) -> any VaultBackupStore
    /// A save keeps a copy on its own queue while the app moves or sweeps rows: a copy whose base alone is written would be swept.
    private let lock = NSLock()

    /// `writingOptions`: always `.atomic`, and the file protection where there is one. No default: a caller that forgets the
    /// protection must not get files without it. The app also excludes `directory` from device backups.
    public convenience init(directory: URL, writingOptions: Data.WritingOptions) {
        self.init(directory: directory, makeFiles: { DirectoryBackupStore(directory: $0, writingOptions: writingOptions) })
    }

    /// Tests play a folder that fails.
    init(directory: URL, makeFiles: @escaping @Sendable (URL) -> any VaultBackupStore) {
        self.directory = directory
        self.makeFiles = makeFiles
    }

    // MARK: Keeping

    /// Keeps `changes` for the open `open` of the vault of `row`, in place of what was kept for it: the older copies go once the new
    /// one was read back. One that cannot be read now (the device is locked) stays, with them. `base` is kept with the changes it
    /// belongs to and never beside others: a wrong base would pass for deletions in a merge. It may be missing (nil, no space for
    /// it, or bytes that are no KDBX file, which are never written): the merge then asks more. Throws when the changes are not
    /// kept; the older copies are then as they were.
    @discardableResult
    public func keep(
        _ changes: NewVaultFile, base: Data?, row: UUID, open: UUID, at date: Date = Date()
    ) throws(VaultStorageError) -> KeptCopy {
        lock.lock()
        defer { lock.unlock() }
        try refuseLinks(downTo: openFolder(row: row, open: open))
        // Older copies that cannot be listed do not stop a new one.
        let older = (try? copies(row: row, open: open)) ?? []
        let folder = folderForCopy(with: base, among: older, in: openFolder(row: row, open: open))
        var isKept = false
        // A base alone says nothing.
        defer { if !isKept, !older.contains(where: { $0.folder == folder }) { try? discard(folder) } }
        let files = try files(Self.changesName, in: folder)
        // The newest is known by its date: never before one that is there, even if the clock was set back.
        let created = older.first.map { max(date, $0.created.addingTimeInterval(0.001)) } ?? date
        let added = try files.add(changes.contents, created: created)
        let copy = KeptCopy(folder: folder, changes: added)
        let readBack = try? files.contents(of: added)
        guard readBack == nil || readBack == changes.contents else {
            try? files.remove(added)
            throw .failed("kept changes not verified")
        }
        isKept = true
        guard readBack != nil else { return copy }
        // Best effort: an older copy that stays is not used while the new one opens.
        for old in older { try? remove(old, keepingFolder: old.folder == folder) }
        return copy
    }

    /// The folder of a copy with this base: the one that holds it already, or a new one with the base in it, if it could be kept.
    private func folderForCopy(with base: Data?, among older: [KeptCopy], in parent: URL) -> URL {
        if let base, let same = older.first(where: { (try? self.base(of: $0)) == base }) { return same.folder }
        let folder = parent.appending(path: UUID().uuidString)
        // The header alone is read. Whoever has clear text in hand by mistake does not get it written.
        guard let base, (try? OuterHeader(bytes: base)) != nil, let files = try? files(Self.baseName, in: folder),
              let added = try? files.add(base, created: Date()) else { return folder }
        if let readBack = try? files.contents(of: added), readBack != base {
            // Changes never lie beside a base that is not theirs: they get a folder without one, whether this one can be removed
            // or not. Without changes, it goes with the next sweep.
            try? files.remove(added)
            return parent.appending(path: UUID().uuidString)
        }
        return folder
    }

    // MARK: Reading

    /// What is kept for the vault of `row`: one value per open, the oldest first.
    public func list(row: UUID) throws(VaultStorageError) -> [KeptChanges] {
        lock.lock()
        defer { lock.unlock() }
        var found: [KeptChanges] = []
        for open in try folders(in: rowFolder(row)) {
            let copies = try copies(row: row, open: open.id)
            if !copies.isEmpty { found.append(KeptChanges(id: open.id, row: row, copies: copies)) }
        }
        return found.sorted { Self.isNewer($1.copies[0], $0.copies[0]) }
    }

    /// The rows with changes kept for them. One that the app does not know is never removed by the store: its changes are to be
    /// moved to the row it became, or offered to the user.
    public func rows() throws(VaultStorageError) -> Set<UUID> {
        lock.lock()
        defer { lock.unlock() }
        var found: Set<UUID> = []
        for row in try folders(in: directory) {
            for open in try folders(in: row.url) where try !copies(row: row.id, open: open.id).isEmpty { found.insert(row.id) }
        }
        return found
    }

    /// The encrypted vault with its changes.
    public func changes(of copy: KeptCopy) throws(VaultStorageError) -> Data {
        try files(Self.changesName, in: copy.folder).contents(of: copy.changes)
    }

    /// The encrypted base of these changes; nil: none was kept.
    public func base(of copy: KeptCopy) throws(VaultStorageError) -> Data? {
        let files = try files(Self.baseName, in: copy.folder)
        guard let kept = try files.list().last else { return nil }
        return try files.contents(of: kept)
    }

    // MARK: Removing and moving

    /// Removes what is kept for one open: its changes are in the file, or the user gave them up. Nothing there: nothing to do.
    public func remove(row: UUID, open: UUID) throws(VaultStorageError) {
        lock.lock()
        defer { lock.unlock() }
        try discard(openFolder(row: row, open: open))
        try Self.removeIfEmpty(rowFolder(row))
    }

    /// Removes all that is kept for a row: the user took the vault off the list, or put another one in the place of its file. Only
    /// that removes changes that were not merged; a row that became another one is moved. Once this returns, they do not come back.
    public func remove(row: UUID) throws(VaultStorageError) {
        lock.lock()
        defer { lock.unlock() }
        try discard(rowFolder(row))
    }

    /// The row `old` is now the row `new`: what is kept for it follows. May be called again, for a copy that a save kept since.
    public func move(row old: UUID, to new: UUID) throws(VaultStorageError) {
        guard old != new else { return }
        lock.lock()
        defer { lock.unlock() }
        for open in try folders(in: rowFolder(old)) {
            let target = openFolder(row: new, open: open.id)
            try refuseLinks(downTo: target)
            for copy in try folders(in: open.url) {
                do {
                    try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
                    try FileManager.default.moveItem(at: copy.url, to: target.appending(path: copy.id.uuidString))
                } catch {
                    throw VaultStorageError(error)
                }
            }
            try Self.removeIfEmpty(open.url)
        }
        try Self.removeIfEmpty(rowFolder(old))
    }

    /// Removes what nothing can use any more: removals that were cut short, and copies without changes, which a write that was cut
    /// short left. Never changes, whatever the row: a row can be unknown because its move was not finished, or because the list of
    /// vaults was lost (`rows`). What cannot be read or removed stays, and does not keep the rest from being swept.
    public func sweep() {
        lock.lock()
        defer { lock.unlock() }
        guard (try? refuseLinks(downTo: directory)) != nil else { return }
        for name in (try? FileManager.default.contentsOfDirectory(atPath: directory.path(percentEncoded: false))) ?? []
        where name.hasPrefix(Self.removedPrefix) && UUID(uuidString: String(name.dropFirst(Self.removedPrefix.count))) != nil {
            try? FileManager.default.removeItem(at: directory.appending(path: name))
        }
        for row in (try? folders(in: directory)) ?? [] {
            for open in (try? folders(in: row.url)) ?? [] {
                for copy in (try? folders(in: open.url)) ?? [] {
                    let changes = try? files(Self.changesName, in: copy.url).list()
                    if changes?.isEmpty == true { try? discard(copy.url) }
                }
                try? Self.removeIfEmpty(open.url)
            }
            try? Self.removeIfEmpty(row.url)
        }
    }

    /// Renames the folder, which removes it in one step, then deletes its files; those that stay go with the next sweep.
    private func discard(_ folder: URL) throws(VaultStorageError) {
        // A link in the place of the folder itself goes, not what it leads to.
        try refuseLinks(downTo: folder.deletingLastPathComponent())
        guard Self.kind(of: folder) != nil else { return }
        let removed = directory.appending(path: Self.removedPrefix + UUID().uuidString)
        do {
            try FileManager.default.moveItem(at: folder, to: removed)
        } catch {
            throw VaultStorageError(error)
        }
        try? FileManager.default.removeItem(at: removed)
    }

    /// Removes one copy; `keepingFolder`: its base serves a newer one.
    private func remove(_ copy: KeptCopy, keepingFolder: Bool) throws(VaultStorageError) {
        guard keepingFolder else { return try discard(copy.folder) }
        try files(Self.changesName, in: copy.folder).remove(copy.changes)
    }

    // MARK: The folders

    private static let changesName = "changes"
    private static let baseName = "base"
    private static let removedPrefix = "removed-"

    private func rowFolder(_ row: UUID) -> URL { directory.appending(path: row.uuidString) }

    private func openFolder(row: UUID, open: UUID) -> URL { rowFolder(row).appending(path: open.uuidString) }

    /// The copies of one open that have changes, the newest first.
    private func copies(row: UUID, open: UUID) throws(VaultStorageError) -> [KeptCopy] {
        var found: [KeptCopy] = []
        for folder in try folders(in: openFolder(row: row, open: open)) {
            for changes in try files(Self.changesName, in: folder.url).list() {
                found.append(KeptCopy(folder: folder.url, changes: changes))
            }
        }
        return found.sorted(by: Self.isNewer)
    }

    private static func isNewer(_ one: KeptCopy, _ other: KeptCopy) -> Bool {
        (one.created, one.changes.id) > (other.created, other.changes.id)
    }

    /// The files of one kind in the folder of a copy.
    private func files(_ name: String, in folder: URL) throws(VaultStorageError) -> any VaultBackupStore {
        let folder = folder.appending(path: name)
        try refuseLinks(downTo: folder)
        return makeFiles(folder)
    }

    /// What is at `url` itself, a link not followed; nil: nothing.
    private static func kind(of url: URL) -> FileAttributeType? {
        // With a slash at its end, the path of a link means what it leads to.
        var path = url.path(percentEncoded: false)
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        return (try? FileManager.default.attributesOfItem(atPath: path))?[.type] as? FileAttributeType
    }

    /// The store makes folders, never links: one in their place would lead it to read or write elsewhere.
    private static func refuseLink(_ url: URL) throws(VaultStorageError) {
        if let kind = kind(of: url), kind != .typeDirectory { throw .failed("not a folder") }
    }

    /// The same for each folder from the store's own, included, to `folder`.
    private func refuseLinks(downTo folder: URL) throws(VaultStorageError) {
        var url = folder
        while url.pathComponents.count > directory.pathComponents.count {
            try Self.refuseLink(url)
            url = url.deletingLastPathComponent()
        }
        try Self.refuseLink(directory)
    }

    /// The folders named by a UUID in `folder`, in no order; none when it does not exist. Anything else there is not ours, a link
    /// included.
    private func folders(in folder: URL) throws(VaultStorageError) -> [(id: UUID, url: URL)] {
        try refuseLinks(downTo: folder)
        let path = folder.path(percentEncoded: false)
        guard FileManager.default.fileExists(atPath: path) else { return [] }
        do {
            return try FileManager.default.contentsOfDirectory(atPath: path).compactMap { name in
                let url = folder.appending(path: name)
                guard let id = UUID(uuidString: name), Self.kind(of: url) == .typeDirectory else { return nil }
                return (id, url)
            }
        } catch {
            throw VaultStorageError(error)
        }
    }

    private static func removeIfEmpty(_ folder: URL) throws(VaultStorageError) {
        let path = folder.path(percentEncoded: false)
        guard (try? FileManager.default.contentsOfDirectory(atPath: path))?.isEmpty == true else { return }
        do {
            try FileManager.default.removeItem(at: folder)
        } catch {
            throw VaultStorageError(error)
        }
    }
}
