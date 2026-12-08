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

/// One group's subgroups (expandable) then its entries.
private struct GroupRows: View {
    let group: DatabaseOutline

    var body: some View {
        ForEach(group.groups) { child in
            DisclosureGroup {
                GroupRows(group: child)
            } label: {
                Label(child.name, systemImage: KadbixSymbol.group.name)
            }
        }
        ForEach(group.entries) { entry in
            Label(entry.title.isEmpty ? String(localized: "Untitled") : entry.title, systemImage: KadbixSymbol.entry.name)
        }
        // The recycle bin last, whatever its place in the file (#113).
        if let bin = group.recycleBin {
            DisclosureGroup {
                GroupRows(group: bin)
            } label: {
                Label(bin.name, systemImage: KadbixSymbol.recycleBin.name)
            }
        }
    }
}
