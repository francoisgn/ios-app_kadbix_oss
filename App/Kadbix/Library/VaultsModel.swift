// SPDX-License-Identifier: MPL-2.0
import Foundation
import Observation

/// State of "My Vaults" (docs/DECISIONS.md ui.home): the list, saved on every change, and each vault's reachability.
@MainActor
@Observable
final class VaultsModel {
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

    /// Lists a file that was just created, with its key file. Off the main actor and within `VaultProbe.timeout`, as `add`.
    /// `isWanted`: asked once the storage service has answered.
    func list(_ url: URL, keyFile: URL?, if isWanted: @MainActor () -> Bool) async {
        let found = await VaultProbe.withTimeout(VaultProbe.timeout, fallback: nil) { () -> (file: VaultFile, keyFile: Data?)? in
            guard let file = try? VaultProbe.vaultFile(for: url) else { return nil }
            return (file, keyFile.flatMap { try? VaultProbe.bookmark(for: $0) })
        }
        guard let found, isWanted() else { return }
        let row = record(found.file, at: .now, row: nil)
        if keyFile != nil, found.keyFile == nil { return }
        // Recording saves the list, which can give the row an older id (`merge`).
        setKeyFile(found.keyFile, for: record(of: url)?.id ?? row)
    }

    @discardableResult
    private func record(_ file: VaultFile, at date: Date, row: VaultRecord.ID?) -> VaultRecord.ID {
        let before = Set(library.records.map(\.id))
        let id = library.recordOpen(file, at: date, row: row)
        // Rows merged into this one leave the list: their stored passwords leave the Keychain (review of #121).
        for gone in before.subtracting(library.records.map(\.id)) { merged(gone, into: id) }
        reachability[id] = .available
        save()
        return id
    }

    /// Remembers the key file a vault unlocked with (a bookmark of its location), or forgets it with nil.
    func rememberKeyFile(_ url: URL?, for id: VaultRecord.ID) {
        let bookmark = url.flatMap { try? VaultProbe.bookmark(for: $0) }
        // A bookmark that could not be made does not erase the one the vault had (review round 1).
        if url != nil, bookmark == nil { return }
        setKeyFile(bookmark, for: id)
    }

    private func setKeyFile(_ bookmark: Data?, for id: VaultRecord.ID) {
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
        change { $0.remove(id) }
        reachability[id] = nil
    }

    /// What is kept elsewhere under a row's id goes with the row: its password in the Keychain, the record of its save.
    private func forget(_ id: VaultRecord.ID) {
        biometricStore.delete(for: id)
        journal?.remove(id)
    }

    /// The row `gone` is now the row `kept`: its password is asked for again, the record of its save follows.
    private func merged(_ gone: VaultRecord.ID, into kept: VaultRecord.ID) {
        biometricStore.delete(for: gone)
        journal?.move(gone, to: kept)
    }

    private func change(_ edit: (inout VaultLibrary) -> Void) {
        edit(&library)
        save()
    }

    /// A failed save keeps the list in memory; the next change retries (the list is a convenience, not the vaults).
    /// While the saved list is unreadable, nothing is written: it is read again first, and kept if it now reads.
    private func save() {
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
    }

    /// The saved rows, updated by the rows opened while the file could not be read: same path → the saved row keeps
    /// its identity, pin and hidden flag and takes the newer bookmark, dates and size; a new path is added.
    private static func merge(saved: VaultLibrary, into current: VaultLibrary) -> VaultLibrary {
        var merged = saved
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
