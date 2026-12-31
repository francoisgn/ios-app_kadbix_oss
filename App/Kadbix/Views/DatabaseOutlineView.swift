// SPDX-License-Identifier: MPL-2.0
import KDBXKit
import SwiftUI

/// The groups and entry titles of an opened database, groups expandable in place. A group's menu adds an entry to it
/// or edits it (LOT-040); entries and groups move, are deleted (#299) and, in the recycle bin, are restored (#213);
/// edits not saved to the file are said on top of the list. A search shows what it finds in place of the groups (LOT-024).
struct DatabaseOutlineView: View {
    let outline: DatabaseOutline
    let search: SearchModel
    /// The edits not in the file yet, if any.
    var unsaved: UnsavedChanges?
    /// Has the report of the last merge, if any (#41).
    var model: UnlockModel?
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
        @Bindable var search = search
        // Once per render: it looks for the bin in the whole tree (0.9 ms for 5 000 entries on a Mac).
        let actions = actions
        Group {
            if let results = search.results {
                SearchResults(results: results, query: search.query, unsaved: unsaved, actions: actions)
            } else {
                listing(actions)
            }
        }
        // Placed by the system for the window's size (ADR 0006).
        .searchable(text: $search.query, prompt: Text("Search"))
        // A query can be a piece of what the vault holds: no correction nor capital is put in it.
        .autocorrectionDisabled()
        .noAutocapitalization()
    }

    private func listing(_ actions: GroupActions) -> some View {
        List {
            if let unsaved { UnsavedChangesSection(changes: unsaved) }
            if let model, let report = model.shownMergeReport {
                MergeReportSection(report: report, read: model.merging.reportRead)
            }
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

/// What a search found, each entry with the groups that lead to it; a row does what it does in the list.
private struct SearchResults: View {
    let results: [DatabaseOutline.SearchResult]
    let query: String
    let unsaved: UnsavedChanges?
    let actions: GroupActions

    var body: some View {
        List {
            if let unsaved { UnsavedChangesSection(changes: unsaved) }
            Section {
                ForEach(results) { result in
                    EntryLink(
                        entry: result.row, path: result.path,
                        // Only in a bin that is turned off, listed and searched as any group.
                        isRestorable: actions.recycleBin.map { result.groups.contains($0) } ?? false, actions: actions)
                }
            }
        }
        .listSectionSpacing(.compact)
        .overlay {
            if results.isEmpty { ContentUnavailableView.search(text: query) }
        }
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
                EntryLink(entry: entry, isRestorable: isRestorable, actions: actions)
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

    private func placeButtons(_ object: DatabaseObject, isSwipe: Bool = false) -> some View {
        RowPlaceButtons(object: object, isRestorable: isRestorable, actions: actions, isSwipe: isSwipe)
    }
}

/// An entry's row, in the list or among the results of a search, which also say where it is.
private struct EntryLink: View {
    let entry: DatabaseOutline.EntryRow
    /// The names of the groups that lead to it; empty: not said.
    var path: [String] = []
    let isRestorable: Bool
    let actions: GroupActions

    var body: some View {
        // Opens the entry's detail (LOT-025): the route is handled by RootView's navigation stack.
        NavigationLink(value: VaultSession.Route.entry(entry.id)) {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: entry.title.isEmpty ? String(localized: "Untitled") : entry.title)
                    if !path.isEmpty {
                        Text(verbatim: path.joined(separator: " › "))
                            .font(.caption).foregroundStyle(.secondary)
                            .lineLimit(2).truncationMode(.head)
                            // Without the name of the sign between two groups.
                            .accessibilityLabel(Text(verbatim: path.joined(separator: ", ")))
                    }
                }
            } icon: {
                Image(systemName: KadbixSymbol.entry.name)
            }
        }
        .contextMenu {
            if actions.isEditable(entry.id) {
                placeButtons(isSwipe: false)
            } else {
                Text("This entry, or a group above it, shares its identifier with another item: it cannot be edited here.")
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) { placeButtons(isSwipe: true) }
    }

    private func placeButtons(isSwipe: Bool) -> some View {
        RowPlaceButtons(object: .entry(entry.id), isRestorable: isRestorable, actions: actions, isSwipe: isSwipe)
    }
}

/// "Restore", "Move…" and "Delete" of a row, when the screen offers them.
private struct RowPlaceButtons: View {
    let object: DatabaseObject
    let isRestorable: Bool
    let actions: GroupActions
    let isSwipe: Bool

    var body: some View {
        if let places = actions.places {
            PlaceButtons(
                actions: PlaceActions(places: places, object: object, isRestorable: isRestorable, recycleBin: actions.recycleBin),
                isSwipe: isSwipe)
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
