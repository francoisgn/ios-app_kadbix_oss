// SPDX-License-Identifier: MPL-2.0
import KDBXKit
import SwiftUI

/// The groups and entry titles of an opened database, groups expandable in place.
struct DatabaseOutlineView: View {
    let outline: DatabaseOutline
    /// The search field's text (LOT-024): kept only while the screen is up, never stored.
    @State private var query = ""

    var body: some View {
        let search = EntrySearch(query)
        Group {
            if search.isEmpty {
                listing
            } else {
                SearchResults(results: outline.search(search), query: query)
            }
        }
        .searchable(text: $query, prompt: Text("Search"))
        // Queries may be fragments of what the vault holds: not learned or reshaped by the keyboard.
        .autocorrectionDisabled()
        .textInputAutocapitalization(.never)
    }

    private var listing: some View {
        List {
            // The vault's own recycle bin gets a section of its own: a small gap sets it apart from the list (owner
            // feedback F7, #129). A bin inside a sub-group stays inline.
            Section {
                GroupRows(group: outline, includesRecycleBin: false)
            }
            if let bin = outline.recycleBin {
                Section {
                    RecycleBinRow(bin: bin)
                }
            }
        }
        // A gap of a few points, not the full section spacing (owner: "petit écart de quelques points", #129).
        .listSectionSpacing(.compact)
        .overlay {
            if outline.entries.isEmpty && outline.groups.isEmpty && outline.recycleBin == nil {
                ContentUnavailableView("Empty Vault", systemImage: KadbixSymbol.emptyVault.name)
            }
        }
    }
}

/// What a search found: each entry with the groups that lead to it; opens the entry's detail like the listing.
private struct SearchResults: View {
    let results: [DatabaseOutline.SearchResult]
    let query: String

    var body: some View {
        List(results) { result in
            NavigationLink(value: VaultSession.Route.entry(result.row.id)) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(result.row.title.isEmpty ? String(localized: "Untitled") : result.row.title)
                    if !result.path.isEmpty {
                        Text(result.path.joined(separator: " › "))
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
        }
        .overlay {
            if results.isEmpty { ContentUnavailableView.search(text: query) }
        }
    }
}

/// One group's rows, in the order `DatabaseOutline.rows` gives: subgroups (expandable), entries, the recycle bin.
private struct GroupRows: View {
    let group: DatabaseOutline
    /// False for the vault's root, whose bin the list shows in its own section.
    var includesRecycleBin = true

    var body: some View {
        ForEach(includesRecycleBin ? group.rows : group.rowsWithoutRecycleBin) { row in
            switch row.kind {
            case .group(let child):
                DisclosureGroup {
                    GroupRows(group: child)
                } label: {
                    Label(child.name, systemImage: KadbixSymbol.group.name)
                }
            case .entry(let entry):
                // Opens the entry's detail (LOT-025): the route is handled by RootView's navigation stack.
                NavigationLink(value: VaultSession.Route.entry(entry.id)) {
                    Label(entry.title.isEmpty ? String(localized: "Untitled") : entry.title, systemImage: KadbixSymbol.entry.name)
                }
            case .recycleBin(let bin):
                RecycleBinRow(bin: bin)
            }
        }
    }
}

/// The recycle bin, expandable like a group, with its own symbol.
private struct RecycleBinRow: View {
    let bin: DatabaseOutline

    var body: some View {
        DisclosureGroup {
            GroupRows(group: bin)
        } label: {
            Label(bin.name, systemImage: KadbixSymbol.recycleBin.name)
        }
    }
}
