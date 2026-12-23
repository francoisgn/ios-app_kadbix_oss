// SPDX-License-Identifier: MPL-2.0
import SwiftUI

/// The groups and entry titles of an opened database, groups expandable in place. A group's menu adds an entry to it
/// or edits it (LOT-040); edits not saved to the file are said on top of the list.
struct DatabaseOutlineView: View {
    let outline: DatabaseOutline
    var hasUnsavedChanges = false
    /// "New Entry" in a group (by its UUID).
    var newEntry: (UUID) -> Void = { _ in }
    /// "Edit Group".
    var editGroup: (UUID) -> Void = { _ in }
    /// Whether a group can be edited (`UnlockModel.isEditable`): its menu could act on another group, or on none.
    var isEditable: (UUID) -> Bool = { _ in true }

    var body: some View {
        List {
            if hasUnsavedChanges {
                // Honest about part 2: the edit is in memory only until LOT-041 (#40) saves it.
                Section {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Not Saved").font(.headline)
                            Text("Your changes stay only until this vault locks. This version cannot save them to the file yet.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: KadbixSymbol.unsaved.name)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            // The vault's own recycle bin gets a section of its own: a small gap sets it apart from the list (owner
            // feedback F7, #129). A bin inside a sub-group stays inline.
            Section {
                GroupRows(group: outline, includesRecycleBin: false, actions: actions)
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

    private var actions: GroupActions { GroupActions(newEntry: newEntry, editGroup: editGroup, isEditable: isEditable) }
}

/// What a group's menu does.
private struct GroupActions {
    let newEntry: (UUID) -> Void
    let editGroup: (UUID) -> Void
    let isEditable: (UUID) -> Bool
}

/// One group's rows, in the order `DatabaseOutline.rows` gives: subgroups (expandable), entries, the recycle bin.
/// Rows are identified by kind and UUID (`OutlineRow.ID`), so a group stays expanded when an edit adds a row.
private struct GroupRows: View {
    let group: DatabaseOutline
    /// False for the vault's root, whose bin the list shows in its own section.
    var includesRecycleBin = true
    /// Nil inside the recycle bin: nothing is added to or edited in a deleted group.
    let actions: GroupActions?

    var body: some View {
        ForEach(includesRecycleBin ? group.rows : group.rowsWithoutRecycleBin) { row in
            switch row.kind {
            case .group(let child):
                DisclosureGroup {
                    GroupRows(group: child, actions: actions)
                } label: {
                    Label(child.name, systemImage: KadbixSymbol.group.name)
                        .contextMenu {
                            if let actions {
                                if actions.isEditable(child.id) {
                                    Button("New Entry", systemImage: KadbixSymbol.add.name) { actions.newEntry(child.id) }
                                    Button("Edit Group", systemImage: KadbixSymbol.edit.name) { actions.editGroup(child.id) }
                                } else {
                                    // Said, not hidden: the user sees why this group has no edit (review of #211).
                                    Text("This group, or one above it, shares its identifier with another group: it cannot be edited here.")
                                }
                            }
                        }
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

/// The recycle bin, expandable like a group, with its own symbol; no menus in it (nothing is added to the bin).
private struct RecycleBinRow: View {
    let bin: DatabaseOutline

    var body: some View {
        DisclosureGroup {
            GroupRows(group: bin, actions: nil)
        } label: {
            Label(bin.name, systemImage: KadbixSymbol.recycleBin.name)
        }
    }
}
