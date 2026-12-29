// SPDX-License-Identifier: MPL-2.0
import Foundation
import Observation

/// The question before a vault that has backups leaves the list.
struct VaultRemoval: Equatable, Sendable {
    let id: VaultRecord.ID
    let name: String
    /// Nil: they could not be counted.
    let backups: Int?
    /// The vault's file was not found: its backups may be all that is left of it.
    let isFileMissing: Bool
}

/// State of "My Vaults" (docs/DECISIONS.md ui.home): the list, saved on every change, and each vault's reachability.
@MainActor
@Observable
final class VaultsModel {
    /// The list of the app, one for all its windows: with one each, a window would write its own over the other's changes.
    static let shared = VaultsModel()

    private(set) var library: VaultLibrary
    /// Last known state per vault; absent until checked.
    private(set) var reachability: [VaultRecord.ID: VaultReachability] = [:]
    /// Vaults being checked right now.
    private(set) var checking: Set<VaultRecord.ID> = []
    private let store: VaultLibraryStore
    private let probe: @Sendable (Data) async -> VaultProbe.Result
    private let resolver: @Sendable (Data) async -> VaultProbe.Resolution
    /// Where vault passwords are kept behind biometrics (LOT-023 part 3).
    let biometricStore: any BiometricStore
    /// The records of saves, which go with their rows (`SaveJournal`); from the session.
    @ObservationIgnored var journal: SaveJournal?
    /// Where the backups are, one folder per row (`VaultBackupFolder`); from the session.
    @ObservationIgnored var backups: URL? { didSet { tidyBackups() } }
    /// The rows that left since the launch, and where their backups went: for a save that ends after (`saveEnded`).
    @ObservationIgnored private var left: [BackupChore] = []
    /// The chores being done (tests await it).
    @ObservationIgnored private(set) var tidying: Task<Void, Never>?
    /// False while the saved list exists but cannot be read (protected data locked): saving would replace it.
    private(set) var canSave: Bool

    init(
        store: VaultLibraryStore = .app(),
        probe: @escaping @Sendable (Data) async -> VaultProbe.Result = { await VaultProbe.check($0) },
        resolver: @escaping @Sendable (Data) async -> VaultProbe.Resolution = { await VaultProbe.resolve($0) },
        biometricStore: any BiometricStore = KeychainBiometricStore()
    ) {
        self.store = store
        self.biometricStore = biometricStore
        self.probe = probe
        self.resolver = resolver
        switch store.load() {
        case .library(let saved):
            library = saved
            canSave = true
        case .unreadable:
            library = VaultLibrary()
            canSave = false
        }
        sweepBiometricItems()
    }

    /// The biometry available now, read once per appearance of My Vaults (not for every row menu).
    private(set) var biometryKind: BiometryKind?

    func refreshBiometry() {
        biometryKind = biometricStore.availableKind()
    }

    /// Removes stored passwords whose row no longer exists (a row removed while the list could not be saved, an
    /// earlier install: Keychain items outlive the app). Only once the list is known.
    private func sweepBiometricItems() {
        guard canSave else { return }
        let rows = Set(library.records.map(\.id))
        for vault in biometricStore.storedVaults() where !rows.contains(vault) { biometricStore.delete(for: vault) }
    }

    /// Adds or refreshes a vault after it opened successfully (the URL must still be accessible); returns its row.
    /// `row`: the row the open started from (reopen, "Locate…"), so a renamed or relocated file keeps its row.
    @discardableResult
    func recordOpened(_ url: URL, at date: Date = .now, row: VaultRecord.ID? = nil) throws -> VaultRecord.ID {
        record(try VaultProbe.vaultFile(for: url), at: date, row: row)
    }

    /// Refreshes a row after a save put a new file in place of the old one. The bookmark is made off the main actor and
    /// within `VaultProbe.timeout` (a provider can be slow to answer); without an answer the row keeps the one it has.
    func recordSaved(_ url: URL, row: VaultRecord.ID) async {
        guard let bookmark = library.records.first(where: { $0.id == row })?.bookmark else { return }
        let file = await VaultProbe.withTimeout(VaultProbe.timeout, fallback: nil) { try? VaultProbe.vaultFile(for: url) }
        // Removed, reopened or re-pointed by "Locate…" meanwhile: the row knows better.
        guard let file, let current = library.records.first(where: { $0.id == row }), current.bookmark == bookmark else { return }
        record(file, at: current.lastOpened ?? .now, row: row)
    }

    /// The row of a file, by where it is.
    func record(of url: URL) -> VaultRecord? {
        let key = url.standardizedFileURL.path(percentEncoded: false)
        return library.records.first { $0.key == key }
    }

    /// Gives a file that could not be listed when it opened its row, for a save. Off the main actor and within
    /// `VaultProbe.timeout`, as `recordSaved`; nil: it still cannot be listed.
    func add(_ url: URL) async -> VaultRecord.ID? {
        let file = await VaultProbe.withTimeout(VaultProbe.timeout, fallback: nil) { try? VaultProbe.vaultFile(for: url) }
        return file.map { record($0, at: .now, row: nil) }
    }

    @discardableResult
    private func record(_ file: VaultFile, at date: Date, row: VaultRecord.ID?) -> VaultRecord.ID {
        let before = Set(library.records.map(\.id))
        let id = library.recordOpen(file, at: date, row: row)
        // Rows merged into this one leave the list: their stored passwords leave the Keychain (review of #121).
        for gone in before.subtracting(library.records.map(\.id)) { merged(gone, into: id) }
        reachability[id] = .available
        save()
        tidyBackups()
        return id
    }

    /// Remembers the key file a vault unlocked with (a bookmark of its location), or forgets it with nil.
    func rememberKeyFile(_ url: URL?, for id: VaultRecord.ID) {
        let bookmark = url.flatMap { try? VaultProbe.bookmark(for: $0) }
        // A bookmark that could not be made does not erase the one the vault had (review round 1).
        if url != nil, bookmark == nil { return }
        guard library.records.first(where: { $0.id == id })?.keyFileBookmark != bookmark else { return }
        library.setKeyFile(bookmark, for: id)
        save()
    }

    /// The vault's remembered key file, resolved like the vault itself (nil: none remembered).
    func keyFile(for record: VaultRecord) async -> UnlockModel.RememberedKeyFile? {
        guard let bookmark = record.keyFileBookmark else { return nil }
        switch await resolver(bookmark) {
        case .url(let url): return .found(url)
        case .notFound: return .notFound
        case .timedOut: return .unavailable
        }
    }

    /// The vault's file, from its bookmark, to hand to the unlock screen; resolved off the main actor and within
    /// `VaultProbe.timeout` (a provider can be slow to answer). A timeout is shown on the row.
    func resolve(_ record: VaultRecord) async -> VaultProbe.Resolution {
        let resolution = await resolver(record.bookmark)
        if resolution == .timedOut, library.records.contains(where: { $0.id == record.id }) {
            reachability[record.id] = .unreachable(.timedOut)
        }
        return resolution
    }

    /// Checks one vault and records what the probe learnt (state, date, size, a fresh bookmark).
    func check(_ id: VaultRecord.ID) async {
        guard let record = library.records.first(where: { $0.id == id }), !checking.contains(id) else { return }
        checking.insert(id)
        let result = await probe(record.bookmark)
        checking.remove(id)
        // Removed, or re-pointed by "Locate…", while it was being checked: the result is about another file.
        guard let index = library.records.firstIndex(where: { $0.id == id }),
              library.records[index].bookmark == record.bookmark else { return }
        reachability[id] = result.reachability
        if let modified = result.modified { library.records[index].lastModified = modified }
        if let size = result.size { library.records[index].fileSize = size }
        if let bookmark = result.refreshedBookmark { library.records[index].bookmark = bookmark }
        save()
    }

    /// Checks every vault, at most four at a time.
    func checkAll() async {
        let ids = library.records.map(\.id)
        for start in stride(from: 0, to: ids.count, by: 4) {
            await withTaskGroup(of: Void.self) { group in
                for id in ids[start..<min(start + 4, ids.count)] {
                    group.addTask { await self.check(id) }
                }
            }
        }
    }

    func pin(_ id: VaultRecord.ID) { change { $0.pin(id) } }
    func unpin(_ id: VaultRecord.ID) { change { $0.unpin(id) } }
    func movePinned(from source: IndexSet, to destination: Int, keeping unlocked: VaultRecord.ID? = nil) {
        change { $0.movePinned(from: source, to: destination, keeping: unlocked) }
    }
    func setHidden(_ hidden: Bool, _ id: VaultRecord.ID) { change { $0.setHidden(hidden, id) } }
    /// Stores the vault's password behind biometrics and records the choice; a failed save records nothing.
    func enableBiometrics(_ password: String, for id: VaultRecord.ID) -> Bool {
        guard (try? biometricStore.save(password, for: id)) != nil else { return false }
        change { $0.setBiometrics(.enabled, for: id) }
        return true
    }

    /// The user declined: nothing is stored, and they are not asked again until they opt in.
    func declineBiometrics(for id: VaultRecord.ID) {
        biometricStore.delete(for: id)
        change { $0.setBiometrics(.declined, for: id) }
    }

    /// Opt in later: asked again after the next unlock with the password. Also used when the stored item is gone.
    func resetBiometrics(for id: VaultRecord.ID) {
        biometricStore.delete(for: id)
        change { $0.setBiometrics(nil, for: id) }
    }

    /// Another vault took the place of this row's file: what is kept for the old one (password, key file, record of a save)
    /// says nothing of it.
    func fileReplaced(_ id: VaultRecord.ID) {
        resetBiometrics(for: id)
        rememberKeyFile(nil, for: id)
        journal?.remove(id)
    }

    func setSort(_ sort: VaultSort) { change { $0.sort = sort } }
    func setShowHidden(_ show: Bool) { change { $0.showHidden = show } }

    func remove(_ id: VaultRecord.ID) {
        forget(id)
        change { library in
            if backups != nil, library.records.contains(where: { $0.id == id }) {
                library.backupChores = BackupChore.removing(id, from: library.backupChores)
                left = BackupChore.removing(id, from: left)
            }
            library.remove(id)
        }
        reachability[id] = nil
        tidyBackups()
    }

    /// What is kept elsewhere under a row's id goes with the row: its password in the Keychain, the record of its save.
    private func forget(_ id: VaultRecord.ID) {
        biometricStore.delete(for: id)
        journal?.remove(id)
    }

    /// The row `gone` is now the row `kept`: its password is asked for again, the record of its save and its backups follow.
    private func merged(_ gone: VaultRecord.ID, into kept: VaultRecord.ID) {
        biometricStore.delete(for: gone)
        journal?.move(gone, to: kept)
        guard backups != nil else { return }
        library.backupChores.append(BackupChore(from: gone, into: kept))
        left.append(BackupChore(from: gone, into: kept))
    }

    /// The question before a row goes; nil when it can go at once, for no backup goes with it.
    func removalQuestion(_ id: VaultRecord.ID) -> VaultRemoval? {
        guard let backups, let record = library.records.first(where: { $0.id == id }) else { return nil }
        let folders = BackupChore.heading(to: id, in: library.backupChores).union([id])
        let count = try? folders.reduce(0) { try $0 + VaultBackupFolder.count(for: $1, in: backups) }
        if count == 0 { return nil }
        return VaultRemoval(
            id: id, name: record.name, backups: count, isFileMissing: reachability[id] == .unreachable(.notFound))
    }

    /// A save of this row ended. It can have made the folder of a row that left meanwhile again.
    func saveEnded(_ id: VaultRecord.ID) {
        let rows = Set(library.records.map(\.id))
        guard !rows.contains(id), var chore = left.last(where: { $0.from == id }) else { return }
        // Where the last row it was merged into went, each one once.
        var passed: Set = [id]
        while let row = chore.into, !rows.contains(row), passed.insert(row).inserted, let next = left.last(where: { $0.from == row }) {
            chore.into = next.into
        }
        change { $0.backupChores.append(chore) }
        tidyBackups()
    }

    /// Does the backup chores of the list, in order, then again at the next launch for those that failed.
    private func tidyBackups() {
        // While the saved list cannot be read, a row removed now can still come back with it.
        guard let backups, canSave, !library.backupChores.isEmpty else { return }
        let before = tidying
        tidying = Task {
            await before?.value
            for chore in library.backupChores where library.backupChores.contains(chore) {
                if await isDone(chore, in: backups) { change { library in library.backupChores.removeAll { $0 == chore } } }
            }
        }
    }

    private func isDone(_ chore: BackupChore, in backups: URL) async -> Bool {
        let rows = Set(library.records.map(\.id))
        // The row is in the list again: its backups are its own.
        guard !rows.contains(chore.from) else { return true }
        // The row they were to go to is lost (a damaged list): they stay where they are, for nobody asked to delete them.
        if let row = chore.into, !rows.contains(row), !library.backupChores.contains(where: { $0.from == row }) { return false }
        return await VaultSaveQueue.afterSaves { (try? VaultBackupFolder.run(chore, in: backups)) != nil }
    }

    private func change(_ edit: (inout VaultLibrary) -> Void) {
        edit(&library)
        save()
    }

    /// A failed save keeps the list in memory; the next change retries (the list is a convenience, not the vaults).
    /// While the saved list is unreadable, nothing is written: it is read again first, and kept if it now reads.
    private func save() {
        let couldSave = canSave
        if !canSave {
            guard case .library(let saved) = store.load() else { return }
            let before = library.records
            library = Self.merge(saved: saved, into: library)
            canSave = true
            // Rows whose id the saved list replaced: their items are keyed by an id that no longer exists.
            for gone in before where !library.records.contains(where: { $0.id == gone.id }) {
                if let kept = library.records.first(where: { $0.key == gone.key }) { merged(gone.id, into: kept.id) }
            }
        }
        try? store.save(library)
        if !couldSave { tidyBackups() }
    }

    /// The saved rows, updated by the rows opened while the file could not be read: same path → the saved row keeps
    /// its identity, pin and hidden flag and takes the newer bookmark, dates and size; a new path is added.
    private static func merge(saved: VaultLibrary, into current: VaultLibrary) -> VaultLibrary {
        var merged = saved
        merged.backupChores += current.backupChores
        for record in current.records {
            if let index = merged.records.firstIndex(where: { $0.key == record.key }) {
                var updated = record
                updated.id = merged.records[index].id
                updated.pinOrder = merged.records[index].pinOrder
                updated.isHidden = merged.records[index].isHidden
                // The Keychain item is keyed by the row's id: the saved row's choice goes with its id.
                updated.biometrics = merged.records[index].biometrics
                merged.records[index] = updated
            } else {
                merged.records.append(record)
            }
        }
        return merged
    }
}
