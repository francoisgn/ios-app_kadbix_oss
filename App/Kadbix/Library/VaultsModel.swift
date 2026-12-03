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

    init(store: VaultLibraryStore = .app()) {
        self.store = store
        library = store.load()
    }

    /// Adds or refreshes a vault after it opened successfully (the URL must still be accessible); returns its row.
    @discardableResult
    func recordOpened(_ url: URL, at date: Date = .now) throws -> VaultRecord.ID {
        let id = library.recordOpen(try VaultProbe.vaultFile(for: url), at: date)
        reachability[id] = .available
        save()
        return id
    }

    /// The vault's file, from its bookmark, to hand to the unlock screen; nil when it no longer resolves.
    func url(for record: VaultRecord) -> URL? {
        var stale = false
        return try? URL(resolvingBookmarkData: record.bookmark, bookmarkDataIsStale: &stale)
    }

    /// Checks one vault and records what the probe learnt (state, date, size, a fresh bookmark).
    func check(_ id: VaultRecord.ID) async {
        guard let record = library.records.first(where: { $0.id == id }), !checking.contains(id) else { return }
        checking.insert(id)
        let result = await VaultProbe.check(record.bookmark)
        checking.remove(id)
        reachability[id] = result.reachability
        guard let index = library.records.firstIndex(where: { $0.id == id }) else { return }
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
    func movePinned(from source: IndexSet, to destination: Int) { change { $0.movePinned(from: source, to: destination) } }
    func setHidden(_ hidden: Bool, _ id: VaultRecord.ID) { change { $0.setHidden(hidden, id) } }
    func setSort(_ sort: VaultSort) { change { $0.sort = sort } }
    func setShowHidden(_ show: Bool) { change { $0.showHidden = show } }

    func remove(_ id: VaultRecord.ID) {
        change { $0.remove(id) }
        reachability[id] = nil
    }

    private func change(_ edit: (inout VaultLibrary) -> Void) {
        edit(&library)
        save()
    }

    /// A failed save keeps the list in memory; the next change retries (the list is a convenience, not the vaults).
    private func save() {
        try? store.save(library)
    }
}
