// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit

/// What the editors start from (LOT-040 part 2), and what cannot be edited.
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
}
