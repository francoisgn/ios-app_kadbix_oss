// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit
import Observation

/// What an editor tells the user after Done did not save (LOT-040, docs/lots/LOT-040-edit-screens.md, error
/// behaviours).
enum EditorNotice: Equatable, Sendable {
    /// The entry or group was changed elsewhere first: the editor reloaded it, nothing was overwritten.
    case changedElsewhere
    /// The entry or group, or the group a new entry goes to, is no longer in the vault: the editor closes.
    case gone
    /// Any other refusal: nothing was changed and the editor stays open.
    case notSaved

    /// The editor closes once the user has read it.
    var closesEditor: Bool { self == .gone }
}

/// The state of the entry editor (LOT-040 part 2): an `EntryDraft` the form binds to, which buttons are enabled, and
/// what Done and Cancel do. Applies to the open vault in memory (`UnlockModel.apply`); saving to the file is LOT-041.
@MainActor
@Observable
final class EntryEditorModel {
    /// The draft the form edits.
    var draft: EntryDraft
    /// The tags as typed, comma-separated; the draft takes them split (KeePass entry help: "separated by commas (or
    /// semicolons)"), so the text field keeps what the user types, trailing comma included.
    var tagsText: String {
        didSet { draft.tags = TagList.split(tagsText) }
    }

    /// Why the last Done did not save; nil once read.
    var notice: EditorNotice?
    private let unlock: UnlockModel

    init(draft: EntryDraft, unlock: UnlockModel) {
        self.draft = draft
        self.unlock = unlock
        tagsText = Self.tagsText(draft.tags)
    }

    /// True for a new entry (title "New Entry"), false for an edit.
    var isNew: Bool {
        if case .new = draft.target { return true }
        return false
    }

    /// The draft's issues, in field order (`EntryDraft.validate()`).
    var issues: [EntryDraftIssue] { draft.validate() }

    /// Done is enabled only when there is something to write and it can be written.
    var canSave: Bool { draft.hasChanges && issues.isEmpty }

    /// Cancel asks before throwing changes away; with nothing changed it just closes.
    var confirmsCancel: Bool { draft.hasChanges }

    /// The issues shown under a custom field.
    func issues(forCustomField id: UUID) -> [EntryDraftIssue] {
        issues.filter { issue in
            switch issue {
            case .emptyKey(let field), .reservedKey(let field), .duplicateKey(let field): field == id
            case .notText(let ref): ref == .custom(id)
            case .expiryWithoutDate: false
            }
        }
    }

    /// The issues shown under a standard field.
    func issues(for field: StandardField) -> [EntryDraftIssue] {
        issues.filter { $0 == .notText(.standard(field)) }
    }

    /// "Expires" turned on or off. Turned on with no stored date, the date starts at `now` for the picker to change.
    func setExpires(_ expires: Bool, now: Date = .now) {
        draft.expires = expires
        if expires, draft.expiryTime == nil { draft.expiryTime = KDBXTimestamp(now) }
    }

    /// "Add Field": a new, plain custom field with an empty name (the name is asked for inline).
    func addCustomField() {
        draft.customFields.append(EntryDraft.CustomField(key: "", text: "", isProtected: false))
    }

    /// Removes custom fields (swipe to delete).
    func removeCustomFields(at offsets: IndexSet) {
        // Highest first, so each index still names the field it named (`remove(atOffsets:)` is SwiftUI's).
        for index in offsets.reversed() { draft.customFields.remove(at: index) }
    }

    /// "Use Password" in the generator: the generated value replaces the password.
    func usePassword(_ password: String) {
        draft.password.text = password
    }

    /// Done: applies the draft to the open vault. Returns true when the editor closes. On a refusal nothing is written;
    /// a draft made stale by another edit is reloaded from the vault, never written over it.
    func save(now: Date = .now) -> Bool {
        guard canSave else { return false }
        do throws(EntryDraftError) {
            try unlock.apply(draft, now: now)
            return true
        } catch {
            switch error {
            case .entryChanged(let uuid):
                guard let fresh = unlock.entryDraft(uuid) else {
                    notice = .gone
                    return false
                }
                draft = fresh
                tagsText = Self.tagsText(fresh.tags)
                notice = .changedElsewhere
            case .edit(.unknownEntry), .edit(.unknownGroup):
                notice = .gone
            case .edit, .invalid:
                notice = .notSaved
            }
            return false
        }
    }

    static func tagsText(_ tags: [String]) -> String {
        tags.joined(separator: ", ")
    }
}
