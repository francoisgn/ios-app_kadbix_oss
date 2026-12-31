// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit

/// The entries and groups of the open vault, for its screens and editors (LOT-040 part 2).
extension VaultSession {
    /// An editor shown as a sheet over the vault (LOT-040): a new entry, or a group. An entry's edit happens in its
    /// detail screen instead (the Edit button, docs/DECISIONS.md `entry.edit_entry_point`).
    enum Editor: Identifiable {
        case newEntry(EntryEditorModel)
        case group(GroupEditorModel)

        var id: ObjectIdentifier {
            switch self {
            case .newEntry(let model): ObjectIdentifier(model)
            case .group(let model): ObjectIdentifier(model)
            }
        }
    }

    /// The editor, the questions and messages about places, the import and the search: they go with the vault's screens.
    func dropWhatIsOnScreen() {
        editor = nil
        places.close()
        imports.close()
        merges.close()
        search.clear()
    }

    /// "New Entry" in a group: the editor starts from a blank draft (`EntryDraft(newEntryIn:of:)`).
    func newEntry(in group: UUID) {
        guard let draft = unlock.newEntryDraft(in: group) else { return }
        editor = .newEntry(EntryEditorModel(draft: draft, unlock: unlock))
    }

    /// "Edit Group".
    func editGroup(_ id: UUID) {
        guard let group = unlock.group(id) else { return }
        editor = .group(GroupEditorModel(group: group, unlock: unlock))
    }

    /// "Edit Top Group": it has no row in the list. Said when its identifier is not its own, instead of doing nothing.
    func editTopGroup() {
        guard let root = unlock.database?.root.uuid else { return }
        guard unlock.hasOwnIdentifier(root) else {
            places.say(.refused(.sharedIdentifier))
            return
        }
        editGroup(root)
    }

    /// Back to the list from the screen of an entry that was deleted, to the bin too, or that went for good with its group.
    func leaveDeleted(_ target: DeletionTarget) {
        let left = path.filter { route in
            guard case .entry(let id) = route else { return true }
            return target != .object(.entry(id)) && unlock.database?.firstEntry(id) != nil
        }
        if left != path { path = left }
    }

    /// Whether the entry's screen offers Edit: the vault is open, the entry's UUID names one entry, and no group above
    /// it has a repeated UUID (`UnlockModel.isEditable`). Otherwise Edit could change another row (review of #211).
    func canEditEntry(_ id: UUID) -> Bool {
        unlock.isEditable(id)
    }

    /// The editor of an entry, for its detail screen's Edit button; nil when locked or not found.
    func entryEditor(_ id: UUID) -> EntryEditorModel? {
        guard let draft = unlock.entryDraft(id) else { return nil }
        let editor = EntryEditorModel(draft: draft, unlock: unlock)
        // The editor may have to wait before it says it: by then the vault may be locked or left, or another one open.
        editor.tell = { [weak places, visit = places.visit] in places?.say($0, of: visit) }
        return editor
    }

    /// The detail of an entry of the open vault; nil when locked or not found.
    /// Read from the database, after `revision`: an edit that keeps the title leaves the outline equal, and the
    /// detail must still show (and copy) the edited values. Read over the whole tree (`firstEntry`), as the outline
    /// lists it: also an entry below a group whose UUID repeats (review of #211).
    func entryDetail(_ id: UUID) -> EntryDetail? {
        _ = unlock.revision
        guard case .opened = unlock.phase, let entry = unlock.database?.firstEntry(id) else { return nil }
        return EntryDetail(entry)
    }
}
