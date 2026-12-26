// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit
import Observation

/// Search in an open vault (LOT-024 part 1, docs/lots/LOT-024-browse-search.md).
extension DatabaseOutline {
    /// A result's identity: the entry's UUID and how many searchable entries before it, in document order, share that
    /// UUID (a malformed file may repeat one). The same from one keystroke to the next, so the list keeps its rows.
    struct SearchResultID: Hashable, Sendable {
        let entry: UUID
        let occurrence: Int
    }

    /// One result: the entry, and the groups that lead to it below the root.
    struct SearchResult: Identifiable, Equatable, Sendable {
        let id: SearchResultID
        let row: EntryRow
        let path: [String]
        let groups: [UUID]
    }

    /// The entries `query` matches (KDBXKit `EntrySearch`, on each entry's text folded with the outline), in document
    /// order: this group's entries, then each subgroup's. Groups whose searching is off are skipped (their subgroups
    /// still count, with their own setting); the recycle bin, wherever it sits, is never searched.
    func search(_ query: EntrySearch) -> [SearchResult] {
        guard !query.isEmpty else { return [] }
        var found: [SearchResult] = []
        var seen: [UUID: Int] = [:]
        collect(query, path: [], groups: [], seen: &seen, into: &found)
        return found
    }

    private func collect(
        _ query: EntrySearch, path: [String], groups ids: [UUID], seen: inout [UUID: Int], into found: inout [SearchResult]
    ) {
        if isSearchable {
            for row in entries {
                let occurrence = seen[row.id, default: 0]
                seen[row.id] = occurrence + 1
                guard query.matches(row.searchText) else { continue }
                found.append(SearchResult(id: SearchResultID(entry: row.id, occurrence: occurrence), row: row, path: path, groups: ids))
            }
        }
        for child in groups {
            child.collect(query, path: path + [child.name], groups: ids + [child.id], seen: &seen, into: &found)
        }
    }
}

/// The search field of the open vault. What is typed there can be a piece of what the vault holds: it is never stored,
/// and it goes with the vault's screen, on every lock and on the way back to My Vaults (`VaultSession`).
@MainActor
@Observable
final class SearchModel {
    let unlock: UnlockModel
    /// Whether the open vault is on screen (the session says).
    @ObservationIgnored var isShown: @MainActor () -> Bool = { true }
    /// The field's text. Refused when no open vault is on screen: a field that goes away can still hand over the word being
    /// composed, after `clear`.
    var query = "" {
        didSet { if !query.isEmpty, !isShown() { query = "" } }
    }

    init(unlock: UnlockModel) {
        self.unlock = unlock
    }

    /// What the query finds in the vault as it is now; nil: nothing to search for, the list shows.
    /// Read after `revision`: an edit that keeps every title leaves the outline equal, and observers of `phase` are not
    /// told, but the entry may no longer match, or match now (as `VaultSession.entryDetail`).
    var results: [DatabaseOutline.SearchResult]? {
        _ = unlock.revision
        let search = EntrySearch(query)
        guard !search.isEmpty, case .opened(let outline) = unlock.phase else { return nil }
        return outline.search(search)
    }

    func clear() {
        query = ""
    }
}
