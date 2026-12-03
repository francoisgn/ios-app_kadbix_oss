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
            if outline.entries.isEmpty && outline.groups.isEmpty {
                ContentUnavailableView("Empty Database", systemImage: "tray")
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
                Label(child.name, systemImage: "folder")
            }
        }
        ForEach(group.entries) { entry in
            Label(entry.title.isEmpty ? String(localized: "Untitled") : entry.title, systemImage: "key")
        }
    }
}
