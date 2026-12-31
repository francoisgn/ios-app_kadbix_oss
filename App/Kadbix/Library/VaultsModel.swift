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
    /// What a vault's storage service is asked (`list`).
    private let service: StorageService
    /// How often the key file of the file at a path was set or forgotten: a late answer about it knows less.
    @ObservationIgnored private var keyFileChanges: [String: Int] = [:]
    /// How often another vault took the place of the file at a path: an answer asked for before is about a file that is gone.
    @ObservationIgnored private var replacements: [String: Int] = [:]
    /// False while the saved list exists but cannot be read (protected data locked): saving would replace it.
    private(set) var canSave: Bool

    init(
        store: VaultLibraryStore = .app(),
        probe: @escaping @Sendable (Data) async -> VaultProbe.Result = { await VaultProbe.check($0) },
        resolver: @escaping @Sendable (Data) async -> VaultProbe.Resolution = { await VaultProbe.resolve($0) },
        biometricStore: any BiometricStore = KeychainBiometricStore(), service: StorageService = StorageService()
    ) {
        self.store = store
        self.service = service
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
        let key = Self.key(of: url)
        return library.records.first { $0.key == key }
    }

    /// Where a file is, as `VaultRecord.key` says it.
    static func key(of url: URL) -> String { url.standardizedFileURL.path(percentEncoded: false) }

    /// Gives a file that could not be listed when it opened its row, for a save. Off the main actor and within
    /// `VaultProbe.timeout`, as `recordSaved`; nil: it still cannot be listed.
    func add(_ url: URL) async -> VaultRecord.ID? {
        let file = await VaultProbe.withTimeout(VaultProbe.timeout, fallback: nil) { try? VaultProbe.vaultFile(for: url) }
        return file.map { record($0, at: .now, row: nil) }
    }

    /// Adds or refreshes the row of a file; returns it. `row`: the row the open started from (reopen, "Locate…"), so a renamed or
    /// relocated file keeps its row.
    @discardableResult
    func record(_ file: VaultFile, at date: Date, row: VaultRecord.ID?) -> VaultRecord.ID {
        let before = Set(library.records.map(\.id))
        let id = library.recordOpen(file, at: date, row: row)
        // Rows merged into this one leave the list: their stored passwords leave the Keychain (review of #121).
        for gone in before.subtracting(library.records.map(\.id)) { merged(gone, into: id) }
        reachability[id] = .available
        save()
        return id
    }

    /// Forgets the key file of a vault.
    func forgetKeyFile(for id: VaultRecord.ID) {
        keyFileChanged(for: id)
        setKeyFile(nil, for: id)
    }

    private func keyFileChanged(for id: VaultRecord.ID) {
        guard let key = library.records.first(where: { $0.id == id })?.key else { return }
        keyFileChanges[key, default: 0] += 1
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
    func setMergesAutomatically(_ merges: Bool, for id: VaultRecord.ID) { change { $0.setMergesAutomatically(merges, for: id) } }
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

    /// Another vault took the place of the file at `url`: what is kept for the old one (password, key file, automatic merges,
    /// record of a save), or was asked about it, says nothing of the new one.
    func fileReplaced(at url: URL) {
        replacements[Self.key(of: url), default: 0] += 1
        guard let id = record(of: url)?.id else { return }
        resetBiometrics(for: id)
        forgetKeyFile(for: id)
        setMergesAutomatically(false, for: id)
        journal?.remove(id)
    }

    func setSort(_ sort: VaultSort) { change { $0.sort = sort } }
    func setShowHidden(_ show: Bool) { change { $0.showHidden = show } }

    func remove(_ id: VaultRecord.ID) {
        keyFileChanged(for: id)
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
                // Turned on while the saved list could not be read: that is a choice too.
                updated.mergesAutomatically = record.mergesAutomatically || merged.records[index].mergesAutomatically
                merged.records[index] = updated
            } else {
                merged.records.append(record)
            }
        }
        return merged
    }
}

/// The row of a file that opened (#399) or was just created (LOT-043, #391), and its key file.
extension VaultsModel {
    /// What a storage service is asked, off the main actor, and how long each answer may take. Tests play a slow one.
    struct StorageService: Sendable {
        var file: @Sendable (URL) throws -> VaultFile = { try VaultProbe.vaultFile(for: $0) }
        var keyFile: @Sendable (URL) throws -> Data = { try VaultProbe.bookmark(for: $0) }
        var limit = VaultProbe.timeout
    }

    /// Lists the file, then remembers its key file (nil: forgets any): one that does not answer does not keep the vault out of the
    /// list. `keyFile` is asked for only then, since a merge can have changed the key meanwhile (#41).
    /// `isWanted`: asked once the vault's service has answered; `isStillWanted`: once the key file's has. `listed`: given the row
    /// at once. False: a service did not answer, or could not; to be tried again.
    @discardableResult
    func list(
        _ url: URL, keyFile: @MainActor () -> URL?, at date: Date = .now, row: VaultRecord.ID? = nil,
        if isWanted: @MainActor () -> Bool,
        then isStillWanted: @MainActor () -> Bool = { true }, listed: @MainActor (VaultRecord.ID) -> Void = { _ in }
    ) async -> Bool {
        let service = service
        let key = Self.key(of: url)
        let place = replacements[key]
        let file = await VaultProbe.withTimeout(service.limit, fallback: nil) { try? service.file(url) }
        guard let file else { return false }
        guard replacements[key] == place, isWanted() else { return true }
        let recorded = record(file, at: date, row: row)
        // Recording saves the list, which can give the row an older id (`merge`): asked by its file.
        listed(record(of: url)?.id ?? recorded)
        return await rememberKeyFile(keyFile(), of: url, if: isStillWanted)
    }

    /// Remembers the key file of the vault at `url` (a bookmark of its location), or forgets it with nil. One that cannot be made
    /// does not erase the one the vault had (review round 1): false.
    @discardableResult
    func rememberKeyFile(_ keyFile: URL?, of url: URL, if isWanted: @MainActor () -> Bool = { true }) async -> Bool {
        let key = Self.key(of: url)
        keyFileChanges[key, default: 0] += 1
        guard let keyFile else {
            if let row = record(of: url) { setKeyFile(nil, for: row.id) }
            return true
        }
        let (service, changes, place) = (service, keyFileChanges[key], replacements[key])
        let bookmark = await VaultProbe.withTimeout(service.limit, fallback: nil) { try? service.keyFile(keyFile) }
        guard let bookmark else { return false }
        // Meanwhile another vault can have taken the place of this one, or been opened there with a key file of its own.
        guard keyFileChanges[key] == changes, replacements[key] == place, isWanted(), let row = record(of: url) else { return true }
        setKeyFile(bookmark, for: row.id)
        return true
    }
}
