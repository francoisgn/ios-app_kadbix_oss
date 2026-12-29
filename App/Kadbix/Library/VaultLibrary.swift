// SPDX-License-Identifier: MPL-2.0
import Foundation

/// What the app learns about a vault file when it opens it (LOT-022): enough to list it again, no secret.
struct VaultFile: Equatable, Sendable {
    /// Identity of the file across opens (its standardised path when the bookmark was made): one row per file.
    var key: String
    /// Security-scoped bookmark to reopen it (ADR 0004).
    var bookmark: Data
    var name: String
    /// Where it lives, as the system names it (iCloud Drive, On My iPhone, a provider's name).
    var location: String?
    var modified: Date?
    var size: Int64?
    /// In iCloud storage (`isUbiquitousItemKey`); false when unknown.
    var isCloud = false
}

/// One vault of "My Vaults".
struct VaultRecord: Identifiable, Equatable, Sendable {
    var id: UUID
    var key: String
    var bookmark: Data
    var name: String
    var location: String?
    var lastOpened: Date?
    var lastModified: Date?
    var fileSize: Int64?
    /// In iCloud storage, as last seen; false when unknown.
    var isCloud = false
    /// Position among the pinned vaults; nil when not pinned.
    var pinOrder: Int?
    var isHidden: Bool
    /// The key file used to unlock this vault, as a bookmark (its location, never its content; LOT-023 part 2).
    var keyFileBookmark: Data?
    /// The user's answer to "unlock with Face ID next time?" (LOT-023 part 3); nil: not asked yet (or asked again).
    var biometrics: BiometricChoice?
}

/// Whether a vault unlocks with biometrics (docs/DECISIONS.md security.biometrics).
enum BiometricChoice: String, Sendable {
    /// Its password is in the Keychain behind biometrics.
    case enabled
    /// The user said no: never asked again unless they opt in from My Vaults.
    case declined
}

/// The backups kept for a row that is gone (docs/DECISIONS.md storage.backups_follow_row): deleted with it when the user removed
/// it, moved to the row it was merged into. Kept in the list until done, so that a failure is tried again. Only what is written
/// here is ever deleted: a folder without a row is left alone, for the list itself can be lost or damaged.
struct BackupChore: Equatable, Sendable {
    var from: VaultRecord.ID
    /// Nil: delete.
    var into: VaultRecord.ID?

    /// The rows whose backups are on their way to `row`, directly or not.
    static func heading(to row: VaultRecord.ID, in chores: [BackupChore]) -> Set<VaultRecord.ID> {
        var found: Set<VaultRecord.ID> = []
        while case let more = Set(chores.filter { $0.into == row || $0.into.map(found.contains) == true }.map(\.from)), more != found {
            found.formUnion(more)
        }
        return found
    }

    /// The same chores once the user removed `row`: what was on its way to it is deleted too, as the question said.
    static func removing(_ row: VaultRecord.ID, from chores: [BackupChore]) -> [BackupChore] {
        let lost = heading(to: row, in: chores)
        return chores.map { lost.contains($0.from) ? BackupChore(from: $0.from, into: nil) : $0 } + [BackupChore(from: row, into: nil)]
    }
}

/// How the unpinned vaults are ordered.
enum VaultSort: String, CaseIterable, Sendable {
    case lastOpened, name, lastModified, size
}

/// The "My Vaults" list (docs/DECISIONS.md ui.home): pinned vaults on top in their own order, the others by `sort`,
/// hidden vaults only when `showHidden`.
struct VaultLibrary: Equatable, Sendable {
    /// Version of the persisted form; readers accept any version (tolerant decoding, CONVENTIONS.md persistence).
    static let currentVersion = 1

    var records: [VaultRecord] = []
    var sort = VaultSort.lastOpened
    var showHidden = false
    /// What is still to be done with backups whose row is gone, in order (`BackupChore`).
    var backupChores: [BackupChore] = []

    /// The rows shown. The unlocked vault is always one of them, even hidden: it must be seen and locked
    /// (docs/DECISIONS.md ui.vault_back).
    private func visible(keeping unlocked: VaultRecord.ID?) -> [VaultRecord] {
        records.filter { showHidden || !$0.isHidden || $0.id == unlocked }
    }

    /// Pinned vaults, in pin order.
    var pinned: [VaultRecord] { pinned(keeping: nil) }

    /// The other vaults, by `sort`.
    var others: [VaultRecord] { others(keeping: nil) }

    /// Pinned vaults, in pin order, with the unlocked one even when it is hidden.
    func pinned(keeping unlocked: VaultRecord.ID?) -> [VaultRecord] {
        visible(keeping: unlocked).filter { $0.pinOrder != nil }.sorted { ($0.pinOrder ?? 0) < ($1.pinOrder ?? 0) }
    }

    /// The other vaults, by `sort`, with the unlocked one even when it is hidden; ties broken by name so the order is
    /// stable.
    func others(keeping unlocked: VaultRecord.ID?) -> [VaultRecord] {
        visible(keeping: unlocked).filter { $0.pinOrder == nil }.sorted { lhs, rhs in
            switch sort {
            case .name: break
            case .lastOpened:
                if lhs.lastOpened != rhs.lastOpened { return (lhs.lastOpened ?? .distantPast) > (rhs.lastOpened ?? .distantPast) }
            case .lastModified:
                if lhs.lastModified != rhs.lastModified {
                    return (lhs.lastModified ?? .distantPast) > (rhs.lastModified ?? .distantPast)
                }
            case .size:
                if lhs.fileSize != rhs.fileSize { return (lhs.fileSize ?? -1) > (rhs.fileSize ?? -1) }
            }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    /// Records the biometric choice of a vault.
    mutating func setBiometrics(_ choice: BiometricChoice?, for id: VaultRecord.ID) {
        guard let index = records.firstIndex(where: { $0.id == id }) else { return }
        records[index].biometrics = choice
    }

    /// Remembers (or forgets, with nil) the key file of a vault.
    mutating func setKeyFile(_ bookmark: Data?, for id: VaultRecord.ID) {
        guard let index = records.firstIndex(where: { $0.id == id }) else { return }
        records[index].keyFileBookmark = bookmark
    }

    /// Records an open: updates a row (bookmark, path, place, dates, size) or adds one, and returns its id. The row is
    /// `row` when the open started from it (its bookmark follows a renamed or moved file, and "Locate…" points it at
    /// the picked file), else the row with the file's path; another row left with the same path is merged into it.
    @discardableResult
    mutating func recordOpen(_ file: VaultFile, at date: Date, row: VaultRecord.ID? = nil) -> UUID {
        let match = row.flatMap { id in records.firstIndex { $0.id == id } } ?? records.firstIndex { $0.key == file.key }
        if let index = match {
            let id = records[index].id
            records[index].key = file.key
            records[index].bookmark = file.bookmark
            records[index].name = file.name
            records[index].location = file.location
            records[index].lastModified = file.modified
            records[index].fileSize = file.size
            records[index].isCloud = file.isCloud
            records[index].lastOpened = date
            // Another row of the same file merges into this one: a pin or a visible state is not lost.
            for other in records where other.key == file.key && other.id != id {
                if records[index].pinOrder == nil, let pin = other.pinOrder { records[index].pinOrder = pin }
                if !other.isHidden { records[index].isHidden = false }
                // A refusal is kept; an enabled row's password goes with its row (its item is deleted by the model),
                // so the surviving row is asked again rather than claiming an item it does not have.
                if records[index].biometrics == nil, other.biometrics == .declined { records[index].biometrics = .declined }
            }
            records.removeAll { $0.key == file.key && $0.id != id }
            return id
        }
        let record = VaultRecord(
            id: UUID(), key: file.key, bookmark: file.bookmark, name: file.name, location: file.location,
            lastOpened: date, lastModified: file.modified, fileSize: file.size, isCloud: file.isCloud, pinOrder: nil,
            isHidden: false)
        records.append(record)
        return record.id
    }

    /// Pins a vault at the end of the pinned section (no effect if already pinned).
    mutating func pin(_ id: VaultRecord.ID) {
        guard let index = records.firstIndex(where: { $0.id == id }), records[index].pinOrder == nil else { return }
        records[index].pinOrder = (records.compactMap(\.pinOrder).max() ?? -1) + 1
    }

    mutating func unpin(_ id: VaultRecord.ID) {
        guard let index = records.firstIndex(where: { $0.id == id }) else { return }
        records[index].pinOrder = nil
        renumberPins(pinnedInOrder: records.filter { $0.pinOrder != nil }.sorted { ($0.pinOrder ?? 0) < ($1.pinOrder ?? 0) })
    }

    /// Reorders the pinned section as shown (`pinned(keeping:)`), with `List`'s move semantics; pinned vaults not shown (hidden)
    /// keep their places among the others.
    mutating func movePinned(from source: IndexSet, to destination: Int, keeping unlocked: VaultRecord.ID? = nil) {
        var shown = pinned(keeping: unlocked)
        let moving = source.map { shown[$0] }
        for index in source.sorted(by: >) { shown.remove(at: index) }
        let target = destination - source.filter { $0 < destination }.count
        shown.insert(contentsOf: moving, at: max(0, min(target, shown.count)))
        let shownIDs = Set(shown.map(\.id))
        var next = shown.makeIterator()
        let all = records.filter { $0.pinOrder != nil }.sorted { ($0.pinOrder ?? 0) < ($1.pinOrder ?? 0) }
        renumberPins(pinnedInOrder: all.map { shownIDs.contains($0.id) ? (next.next() ?? $0) : $0 })
    }

    mutating func setHidden(_ hidden: Bool, _ id: VaultRecord.ID) {
        guard let index = records.firstIndex(where: { $0.id == id }) else { return }
        records[index].isHidden = hidden
    }

    /// Forgets a vault (the file itself is untouched).
    mutating func remove(_ id: VaultRecord.ID) {
        records.removeAll { $0.id == id }
    }

    private mutating func renumberPins(pinnedInOrder: [VaultRecord]) {
        for (position, record) in pinnedInOrder.enumerated() {
            if let index = records.firstIndex(where: { $0.id == record.id }) { records[index].pinOrder = position }
        }
    }
}
