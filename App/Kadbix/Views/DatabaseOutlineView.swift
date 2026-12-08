// SPDX-License-Identifier: MPL-2.0
import SwiftUI

/// The groups and entry titles of an opened database, groups expandable in place.
struct DatabaseOutlineView: View {
    let outline: DatabaseOutline

    var body: some View {
        List {
            GroupRows(group: outline)
        }
        .overlay {
            if outline.entries.isEmpty && outline.groups.isEmpty && outline.recycleBin == nil {
                ContentUnavailableView("Empty Vault", systemImage: KadbixSymbol.emptyVault.name)
            }
        }
    }
}

/// One group's rows, in the order `DatabaseOutline.rows` gives: subgroups (expandable), entries, the recycle bin.
private struct GroupRows: View {
    let group: DatabaseOutline

    var body: some View {
        ForEach(group.rows) { row in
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
                DisclosureGroup {
                    GroupRows(group: bin)
                } label: {
                    Label(bin.name, systemImage: KadbixSymbol.recycleBin.name)
                }
            }
        }
    }
}
