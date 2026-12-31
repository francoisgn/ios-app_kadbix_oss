// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit

/// What the editors start from (LOT-040 part 2), what cannot be edited, and what their Done does.
extension UnlockModel {
    /// Whether the object with this UUID can be edited: the vault is open, the UUID names one object of its kind, and no
    /// group above it has a repeated UUID. Nothing is while the vault is being saved.
    func isEditable(_ id: UUID) -> Bool {
        !isSaving && hasOwnIdentifier(id)
    }

    /// `isEditable` whatever the save does: what a screen explains when it is false.
    func hasOwnIdentifier(_ id: UUID) -> Bool {
        database != nil && !uneditableUUIDs.contains(id)
    }

    /// A draft of an entry of the open vault; nil when locked, when the entry is not there ("Entry Not Available"),
    /// or when it is not editable (`isEditable`).
    func entryDraft(_ id: UUID) -> EntryDraft? {
        guard isEditable(id) else { return nil }
        return database.flatMap { EntryDraft(editing: id, in: $0) }
    }

    /// A blank draft of a new entry in the group `parent` (EntryDraft: default user name, the vault's protection); nil
    /// when the group is not editable (the entry could land in another group with that UUID, or nowhere).
    func newEntryDraft(in parent: UUID) -> EntryDraft? {
        guard isEditable(parent) else { return nil }
        return database.map { EntryDraft(newEntryIn: parent, of: $0) }
    }

    /// A group of the open vault, as stored, for its editor; nil when it is not editable.
    func group(_ id: UUID) -> Group? {
        guard isEditable(id) else { return nil }
        return database?.group(id)
    }

    // MARK: Edits (LOT-040 part 2)

    /// Applies an entry draft to the open database (in memory, not saved). Throws as `EntryDraft.apply` does, the
    /// database then unchanged; a locked vault refuses it as a missing entry or group. Returns whether it wrote: never
    /// while the vault is being saved (the editors' Done is disabled then).
    @discardableResult
    func apply(_ draft: EntryDraft, now: Date = .now) throws(EntryDraftError) -> Bool {
        guard !isSaving else { return false }
        guard var copy = database else {
            switch draft.target {
            case .existing(let uuid): throw .edit(.unknownEntry(uuid))
            case .new(let parent, _): throw .edit(.unknownGroup(parent))
            }
        }
        guard try draft.apply(to: &copy, now: KDBXTimestamp(now)) else { return false }
        commit(copy)
        return true
    }

    /// Replaces a group's own fields (name, notes, tags) through LOT-014 `update(_:now:)`, in memory, not saved. As
    /// `apply`, it writes nothing and returns false while the vault is being saved.
    @discardableResult
    func update(_ group: Group, now: Date = .now) throws(DatabaseEditError) -> Bool {
        guard !isSaving else { return false }
        guard var copy = database else { throw .unknownGroup(group.uuid) }
        try copy.update(group, now: KDBXTimestamp(now))
        commit(copy)
        return true
    }
}
