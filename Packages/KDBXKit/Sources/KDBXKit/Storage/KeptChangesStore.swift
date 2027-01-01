// SPDX-License-Identifier: MPL-2.0
import Foundation

/// Keeps the unsaved changes of a vault whose file was changed elsewhere, until they are merged
/// (docs/lots/LOT-044-keep-unsaved.md, #398). A copy is two KDBX files: the vault with its changes, and its base, the last
/// version it has in common with the file. Both are encrypted with the vault's own key before they come here.
///
/// On disk: `<row>/<open>/<copy>/changes/` and `…/base/`, each a `DirectoryBackupStore`. The three names are UUIDs: no path tells
/// the vault's name or its file. A copy counts once its changes are there; they are written last, and removed first.
///
/// The store holds paths, never bytes: what it is given stays the caller's, and what it reads back to check goes before the call
/// returns. Every call blocks, and one waits for the other: the app shares one store, and calls it off the main actor.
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
    /// A save keeps a copy on its own queue while the app moves or sweeps rows.
    private let lock = NSLock()

    /// `writingOptions`: `.atomic`, to which the app adds the file protection; it also excludes `directory` from device backups.
    public convenience init(directory: URL, writingOptions: Data.WritingOptions = .atomic) {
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
    /// belongs to and never beside others: a wrong base would pass for deletions in a merge. It may be missing (nil, or no space
    /// for it): the merge then asks more. Throws when the changes are not kept; the older copies are then as they were.
    @discardableResult
    public func keep(
        _ changes: NewVaultFile, base: Data?, row: UUID, open: UUID, at date: Date = Date()
    ) throws(VaultStorageError) -> KeptCopy {
        lock.lock()
        defer { lock.unlock() }
        // Older copies that cannot be listed do not stop a new one.
        let older = (try? copies(row: row, open: open)) ?? []
        let folder = try folderForCopy(with: base, among: older, in: openFolder(row: row, open: open))
        var isKept = false
        // A base alone says nothing.
        defer { if !isKept, !older.contains(where: { $0.folder == folder }) { try? removeCopy(folder) } }
        let files = makeFiles(folder.appending(path: Self.changesName))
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
    private func folderForCopy(
        with base: Data?, among older: [KeptCopy], in parent: URL
    ) throws(VaultStorageError) -> URL {
        if let base, let same = older.first(where: { (try? self.base(in: $0.folder)) == base }) { return same.folder }
        let folder = parent.appending(path: UUID().uuidString)
        guard let base else { return folder }
        let files = makeFiles(folder.appending(path: Self.baseName))
        guard let added = try? files.add(base, created: Date()) else { return folder }
        if let readBack = try? files.contents(of: added), readBack != base {
            // Changes never lie beside a base that is not theirs.
            try files.remove(added)
        }
        return folder
    }

    // MARK: Reading

    /// What is kept for the vault of `row`: one value per open, the oldest first.
    public func list(row: UUID) throws(VaultStorageError) -> [KeptChanges] {
        lock.lock()
        defer { lock.unlock() }
        var found: [KeptChanges] = []
        for open in try Self.folders(in: rowFolder(row)) {
            let copies = try copies(row: row, open: open.id)
            if !copies.isEmpty { found.append(KeptChanges(id: open.id, row: row, copies: copies)) }
        }
        return found.sorted { Self.isNewer($1.copies[0], $0.copies[0]) }
    }

    /// The encrypted vault with its changes.
    public func changes(of copy: KeptCopy) throws(VaultStorageError) -> Data {
        lock.lock()
        defer { lock.unlock() }
        return try makeFiles(copy.folder.appending(path: Self.changesName)).contents(of: copy.changes)
    }

    /// The encrypted base of these changes; nil: none was kept.
    public func base(of copy: KeptCopy) throws(VaultStorageError) -> Data? {
        lock.lock()
        defer { lock.unlock() }
        return try base(in: copy.folder)
    }

    // MARK: Removing and moving

    /// Removes what is kept for one open: its changes are in the file, or the user gave them up. Nothing there: nothing to do.
    public func remove(row: UUID, open: UUID) throws(VaultStorageError) {
        lock.lock()
        defer { lock.unlock() }
        try removeOpen(openFolder(row: row, open: open))
        try Self.removeIfEmpty(rowFolder(row))
    }

    /// Removes all that is kept for a row: the vault left the list, or another one took the place of its file.
    public func remove(row: UUID) throws(VaultStorageError) {
        lock.lock()
        defer { lock.unlock() }
        try removeRow(rowFolder(row))
    }

    /// The row `old` is now the row `new`: what is kept for it follows. May be called again, for a copy that a save kept since.
    public func move(row old: UUID, to new: UUID) throws(VaultStorageError) {
        guard old != new else { return }
        lock.lock()
        defer { lock.unlock() }
        for open in try Self.folders(in: rowFolder(old)) {
            let target = openFolder(row: new, open: open.id)
            for copy in try Self.folders(in: open.url) {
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

    /// Removes what nothing can use any more: the rows that are not in `known`, and copies without changes, which a write that was
    /// cut short left. Call it only with a list of rows that could be read, or unsaved changes would go. What cannot be read or
    /// removed stays, and does not keep the rest from being swept.
    public func sweep(keeping known: Set<UUID>) {
        lock.lock()
        defer { lock.unlock() }
        for row in (try? Self.folders(in: directory)) ?? [] {
            guard known.contains(row.id) else {
                try? removeRow(row.url)
                continue
            }
            for open in (try? Self.folders(in: row.url)) ?? [] {
                for copy in (try? Self.folders(in: open.url)) ?? [] {
                    let changes = try? makeFiles(copy.url.appending(path: Self.changesName)).list()
                    if changes?.isEmpty == true { try? Self.removeItem(copy.url) }
                }
                try? Self.removeIfEmpty(open.url)
            }
            try? Self.removeIfEmpty(row.url)
        }
    }

    /// The changes first: cut short, this leaves at most a base alone, which is not listed and goes with the next sweep.
    private func removeCopy(_ folder: URL) throws(VaultStorageError) {
        try Self.removeItem(folder.appending(path: Self.changesName))
        try Self.removeItem(folder)
    }

    private func removeOpen(_ folder: URL) throws(VaultStorageError) {
        for copy in try Self.folders(in: folder) { try removeCopy(copy.url) }
        try Self.removeItem(folder)
    }

    private func removeRow(_ folder: URL) throws(VaultStorageError) {
        for open in try Self.folders(in: folder) { try removeOpen(open.url) }
        try Self.removeItem(folder)
    }

    /// Removes one copy; `keepingFolder`: its base serves a newer one.
    private func remove(_ copy: KeptCopy, keepingFolder: Bool) throws(VaultStorageError) {
        guard keepingFolder else { return try removeCopy(copy.folder) }
        try makeFiles(copy.folder.appending(path: Self.changesName)).remove(copy.changes)
    }

    // MARK: The folders

    private static let changesName = "changes"
    private static let baseName = "base"

    private func rowFolder(_ row: UUID) -> URL { directory.appending(path: row.uuidString) }

    private func openFolder(row: UUID, open: UUID) -> URL { rowFolder(row).appending(path: open.uuidString) }

    /// The copies of one open that have changes, the newest first.
    private func copies(row: UUID, open: UUID) throws(VaultStorageError) -> [KeptCopy] {
        var found: [KeptCopy] = []
        for folder in try Self.folders(in: openFolder(row: row, open: open)) {
            for changes in try makeFiles(folder.url.appending(path: Self.changesName)).list() {
                found.append(KeptCopy(folder: folder.url, changes: changes))
            }
        }
        return found.sorted(by: Self.isNewer)
    }

    private static func isNewer(_ one: KeptCopy, _ other: KeptCopy) -> Bool {
        (one.created, one.changes.id) > (other.created, other.changes.id)
    }

    private func base(in folder: URL) throws(VaultStorageError) -> Data? {
        let files = makeFiles(folder.appending(path: Self.baseName))
        guard let kept = try files.list().last else { return nil }
        return try files.contents(of: kept)
    }

    /// The folders named by a UUID in `folder`, in no order; none when it does not exist. Anything else there is not ours.
    private static func folders(in folder: URL) throws(VaultStorageError) -> [(id: UUID, url: URL)] {
        let path = folder.path(percentEncoded: false)
        guard FileManager.default.fileExists(atPath: path) else { return [] }
        do {
            return try FileManager.default.contentsOfDirectory(atPath: path).compactMap { name in
                UUID(uuidString: name).map { ($0, folder.appending(path: name)) }
            }
        } catch {
            throw VaultStorageError(error)
        }
    }

    private static func removeItem(_ url: URL) throws(VaultStorageError) {
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else { return }
        do {
            try FileManager.default.removeItem(at: url)
        } catch {
            throw VaultStorageError(error)
        }
    }

    private static func removeIfEmpty(_ folder: URL) throws(VaultStorageError) {
        let path = folder.path(percentEncoded: false)
        if (try? FileManager.default.contentsOfDirectory(atPath: path))?.isEmpty == true { try removeItem(folder) }
    }
}
