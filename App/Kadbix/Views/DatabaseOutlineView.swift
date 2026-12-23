// SPDX-License-Identifier: MPL-2.0
import KDBXKit
import SwiftUI

/// The groups and entry titles of an opened database, groups expandable in place. A group's menu adds an entry to it
/// or edits it (LOT-040); entries and groups move, are deleted (#299) and, in the recycle bin, are restored (#213);
/// edits not saved to the file are said on top of the list.
struct DatabaseOutlineView: View {
    let outline: DatabaseOutline
    /// The edits not in the file yet, if any.
    var unsaved: UnsavedChanges?
    /// Restore, Move and Delete; nil: none of them.
    var places: PlacesModel?
    /// "New Entry" in a group (by its UUID).
    var newEntry: (UUID) -> Void = { _ in }
    /// "Edit Group".
    var editGroup: (UUID) -> Void = { _ in }
    /// "Edit Top Group", in the header that names it.
    var editTopGroup: () -> Void = {}
    /// Whether a group can be edited (`UnlockModel.isEditable`): its menu could act on another group, or on none.
    var isEditable: (UUID) -> Bool = { _ in true }

    var body: some View {
        // Once per render: it looks for the bin in the whole tree (0.9 ms for 5 000 entries on a Mac).
        let actions = actions
        List {
            if let unsaved { UnsavedChangesSection(changes: unsaved) }
            // The vault's own recycle bin gets a section of its own: a small gap sets it apart from the list (owner
            // feedback F7, #129). A bin inside a sub-group stays inline.
            Section {
                GroupRows(group: outline, includesRecycleBin: false, actions: actions)
            } header: {
                TopGroupHeader(name: UnlockModel.shownName(outline.name), isSaving: actions.isSaving, edit: editTopGroup)
            }
            if let bin = outline.recycleBin {
                Section {
                    RecycleBinRow(bin: bin, actions: actions)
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

    private var actions: GroupActions {
        GroupActions(
            newEntry: newEntry, editGroup: editGroup, isEditable: isEditable, isSaving: unsaved?.isSaving ?? false, places: places,
            recycleBin: places?.unlock.database?.recycleBinGroup)
    }
}

/// The top group's name over what it holds, and its Edit button (#213): it has no row, so no menu, and its name shows nowhere
/// else (the screen's title is the vault's, #114).
private struct TopGroupHeader: View {
    let name: String
    let isSaving: Bool
    let edit: () -> Void

    var body: some View {
        HStack {
            Text(verbatim: name).textCase(nil).accessibilityAddTraits(.isHeader)
            Spacer()
            Button("Edit Top Group", systemImage: KadbixSymbol.edit.name, action: edit)
                .buttonStyle(CardIconButtonStyle())
                .disabled(isSaving)
        }
    }
}

/// What the menus of the rows do.
private struct GroupActions {
    let newEntry: (UUID) -> Void
    let editGroup: (UUID) -> Void
    let isEditable: (UUID) -> Bool
    /// The vault is being saved: no edit until it is done.
    let isSaving: Bool
    let places: PlacesModel?
    /// The bin, also when it is turned off and listed as any group: what it holds can still be restored.
    let recycleBin: UUID?
}

/// One group's rows, in the order `DatabaseOutline.rows` gives: subgroups (expandable), entries, the recycle bin.
/// Rows are identified by kind and UUID (`OutlineRow.ID`), so a group stays expanded when an edit adds a row.
private struct GroupRows: View {
    let group: DatabaseOutline
    /// False for the vault's root, whose bin the list shows in its own section.
    var includesRecycleBin = true
    /// True inside the recycle bin: nothing is added to or edited in a deleted group.
    var isDeleted = false
    /// True inside the group the vault names as its bin, on or off.
    var isRestorable = false
    let actions: GroupActions

    var body: some View {
        ForEach(includesRecycleBin ? group.rows : group.rowsWithoutRecycleBin) { row in
            switch row.kind {
            case .group(let child):
                DisclosureGroup {
                    GroupRows(
                        group: child, isDeleted: isDeleted, isRestorable: isRestorable || child.id == actions.recycleBin, actions: actions)
                } label: {
                    Label(child.name, systemImage: KadbixSymbol.group.name)
                        .contextMenu { groupMenu(child.id) }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) { placeButtons(.group(child.id), isSwipe: true) }
                }
            case .entry(let entry):
                // Opens the entry's detail (LOT-025): the route is handled by RootView's navigation stack.
                NavigationLink(value: VaultSession.Route.entry(entry.id)) {
                    Label(entry.title.isEmpty ? String(localized: "Untitled") : entry.title, systemImage: KadbixSymbol.entry.name)
                }
                .contextMenu {
                    if actions.isEditable(entry.id) {
                        placeButtons(.entry(entry.id))
                    } else {
                        Text("This entry, or a group above it, shares its identifier with another item: it cannot be edited here.")
                    }
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: false) { placeButtons(.entry(entry.id), isSwipe: true) }
            case .recycleBin(let bin):
                RecycleBinRow(bin: bin, actions: actions)
            }
        }
    }

    @ViewBuilder private func groupMenu(_ id: UUID) -> some View {
        if actions.isEditable(id) {
            if !isDeleted {
                Button("New Entry", systemImage: KadbixSymbol.add.name) { actions.newEntry(id) }
                    .disabled(actions.isSaving)
                Button("Edit Group", systemImage: KadbixSymbol.edit.name) { actions.editGroup(id) }
                    .disabled(actions.isSaving)
            }
            placeButtons(.group(id))
        } else {
            // Said, not hidden: the user sees why this group has no edit (review of #211).
            Text("This group, or one above it, shares its identifier with another group: it cannot be edited here.")
        }
    }

    @ViewBuilder private func placeButtons(_ object: DatabaseObject, isSwipe: Bool = false) -> some View {
        if let places = actions.places {
            let isBin = actions.recycleBin.map { object == .group($0) } ?? false
            PlaceButtons(
                actions: PlaceActions(places: places, object: object, isRestorable: isRestorable, isBin: isBin), isSwipe: isSwipe)
        }
    }
}

/// The recycle bin, expandable like a group, with its own symbol. Nothing is added to it; what it holds can be restored or
/// moved, the bin itself stays, and can be emptied (#299).
private struct RecycleBinRow: View {
    let bin: DatabaseOutline
    let actions: GroupActions
    private var isEmpty: Bool { bin.entries.isEmpty && bin.groups.isEmpty }

    var body: some View {
        DisclosureGroup {
            GroupRows(group: bin, isDeleted: true, isRestorable: true, actions: actions)
        } label: {
            Label(bin.name, systemImage: KadbixSymbol.recycleBin.name)
                .contextMenu {
                    if let places = actions.places { EmptyBinButton(places: places).disabled(isEmpty) }
                    Text(isEmpty ? PlaceMessage.reason(.binEmpty) : PlaceMessage.reason(.recycleBin))
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    if let places = actions.places, !isEmpty { EmptyBinButton(places: places, isSwipe: true) }
                }
        }
    }
}
