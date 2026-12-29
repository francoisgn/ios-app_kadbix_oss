// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit
import Observation
import SwiftUI

/// What an editor tells the user after Done did not save (LOT-040, docs/lots/LOT-040-edit-screens.md, error
/// behaviours).
enum EditorNotice: Equatable, Sendable {
    /// The entry or group was changed elsewhere first: the editor reloaded it, nothing was overwritten.
    case changedElsewhere
    /// The entry or group, or the group a new entry goes to, is no longer in the vault: the editor closes.
    case gone
    /// The entry was moved to the recycle bin, or the group a new entry goes to is in it (KDBX-NOTES G23): nothing
    /// written. The editor offers the way out (`leaveRecycleBin`) and stays, with what was typed (#213).
    case inRecycleBin
    /// Any other refusal: nothing was changed and the editor stays open.
    case notSaved

    /// The editor closes once the user has read it.
    var closesEditor: Bool { self == .gone }
}

/// The state of the entry editor (LOT-040 part 2): an `EntryDraft` the form binds to, which buttons are enabled, and
/// what Done and Cancel do. Applies to the open vault in memory (`UnlockModel.apply`); saving to the file is LOT-041.
@MainActor
@Observable
final class EntryEditorModel: UnfinishedEdit {
    /// The draft the form edits. Its issues and whether it changed are worked out once per change, not per read: a
    /// render reads them many times (review of #211).
    var draft: EntryDraft {
        didSet {
            touched = true
            refresh()
        }
    }

    /// The user changed the draft since it was made (or reloaded). Text typed into a value that is not text is an
    /// issue but no change (`hasChanges` stays false, review round 3 of #203): it must still be asked about on Cancel.
    private var touched = false

    /// The draft's issues, in field order (`EntryDraft.validate()`).
    private(set) var issues: [EntryDraftIssue] = []
    /// Whether `apply` would write something (`EntryDraft.hasChanges`).
    private(set) var hasChanges = false
    /// "Expires" put a date the entry did not have, for the picker: turning it off again takes the date back, so
    /// on-then-off is no change (review of #211).
    private var seededExpiry = false
    /// The tags as typed, comma-separated; the draft takes them split (KeePass entry help: "separated by commas (or
    /// semicolons)"), so the text field keeps what the user types, trailing comma included.
    var tagsText: String {
        didSet { draft.tags = TagList.split(tagsText) }
    }

    /// The hidden values that typing replaced (#217).
    private var typedOver = TypedOver()
    /// What VoiceOver is told (tests listen).
    @ObservationIgnored var announce: @MainActor (String) -> Void = { AccessibilityNotification.Announcement($0).post() }

    /// Why the last Done did not save; nil once read.
    var notice: EditorNotice? {
        didSet { sayPlace() }
    }
    /// "Choose Another Group…", while its picker is up.
    var groupPicker: GroupPickerModel?
    /// Says where "Restore the Entry" put it, on the vault's screens: the editor closes. From the session.
    @ObservationIgnored var tell: @MainActor (PlaceNotice) -> Void = { _ in }
    /// Where "Restore the Entry" put it, until it is said.
    @ObservationIgnored private var restored: PlaceNotice?
    let unlock: UnlockModel

    init(draft: EntryDraft, unlock: UnlockModel) {
        self.draft = draft
        self.unlock = unlock
        tagsText = Self.tagsText(draft.tags)
        refresh()
        unlock.editing = self
    }

    private func refresh() {
        issues = draft.validate()
        hasChanges = draft.hasChanges
    }

    /// True for a new entry (title "New Entry"), false for an edit.
    var isNew: Bool {
        if case .new = draft.target { return true }
        return false
    }

    /// Done is enabled only when there is something to write and it can be written, not while the vault is being saved.
    var canSave: Bool { hasChanges && issues.isEmpty && !unlock.isSaving }

    /// Cancel asks before throwing changes away, also when what the user did is an issue rather than a change; an
    /// untouched draft just closes, even with issues of the stored entry.
    var confirmsCancel: Bool { hasChanges || (touched && !issues.isEmpty) }

    /// The issues shown under a custom field.
    func issues(forCustomField id: UUID) -> [EntryDraftIssue] {
        issues.filter { issue in
            switch issue {
            case .emptyKey(let field), .untrimmedKey(let field), .reservedKey(let field), .duplicateKey(let field),
                 .unwritableKey(let field):
                field == id
            case .notText(let ref), .unwritableCharacter(let ref): ref == .custom(id)
            case .unwritableTag, .expiryWithoutDate: false
            }
        }
    }

    /// The issues shown under a standard field.
    func issues(for field: StandardField) -> [EntryDraftIssue] {
        issues.filter { $0 == .notText(.standard(field)) || $0 == .unwritableCharacter(.standard(field)) }
    }

    /// The issues shown under the tags.
    var tagIssues: [EntryDraftIssue] {
        issues.filter { if case .unwritableTag = $0 { true } else { false } }
    }

    /// "Clear" on a value that is not text (binary bytes a file stored as protected): the field becomes empty text.
    func clearValue(_ field: StandardField) {
        draft[field].clear()
    }

    /// "Clear" on a custom field whose value is not text.
    func clearCustomField(_ id: UUID) {
        guard let index = draft.customFields.firstIndex(where: { $0.id == id }) else { return }
        draft.customFields[index].clear()
    }

    /// The text of a field, whatever its kind; nil: a custom field that is gone.
    private subscript(text field: EntryDraftFieldRef) -> String? {
        get {
            switch field {
            case .standard(let field): draft[field].text
            case .custom(let id): draft.customFields.first { $0.id == id }?.text
            }
        }
        set {
            guard let newValue else { return }
            switch field {
            case .standard(let field): draft[field].text = newValue
            case .custom(let id):
                guard let index = draft.customFields.firstIndex(where: { $0.id == id }) else { return }
                draft.customFields[index].text = newValue
            }
        }
    }

    /// The user typed in a field that shows only dots; asked before the draft takes `text`. VoiceOver is told when the hidden
    /// value goes: the dots say nothing.
    func willType(_ text: String, inHidden field: EntryDraftFieldRef) {
        guard typedOver.typed(text, over: self[text: field] ?? "", in: field) else { return }
        announce(String(localized: TypedOverNotice.message))
    }

    /// The text of a field changed, shown or not: a lost value that is there again is not lost any more.
    func typed(in field: EntryDraftFieldRef) {
        if let text = self[text: field] { typedOver.settle(text, in: field) }
    }

    /// Whether typing replaced the hidden value of this field, and it can be put back.
    func isTypedOver(_ field: EntryDraftFieldRef) -> Bool {
        self[text: field].map { typedOver.value(of: field, now: $0) != nil } ?? false
    }

    /// "Put the Previous Value Back".
    func putBack(_ field: EntryDraftFieldRef) {
        guard isTypedOver(field) else { return }
        self[text: field] = typedOver.take(field)
    }

    /// "Expires" turned on or off. Turned on with no date, the date starts at `now` for the picker to change; turned
    /// off again, that seeded date goes, so the entry is back as it was. A stored date stays (the engine keeps it).
    func setExpires(_ expires: Bool, now: Date = .now) {
        if expires, draft.expiryTime == nil {
            seededExpiry = true
            draft.expiryTime = KDBXTimestamp(now)
        } else if !expires, seededExpiry {
            seededExpiry = false
            draft.expiryTime = nil
        }
        draft.expires = expires
    }

    /// The stored expiry date as the picker can show it: nil when it is outside the years 1 to 9999 the format's dates
    /// cover (XSD `TDateTime`; a binary value can hold any `Int64`, review of #211). The picker then starts at now
    /// and the editor says the stored date cannot be shown; nothing changes until the user picks.
    var expiryPickerDate: Date? {
        guard let stamp = draft.expiryTime, Self.pickableSeconds.contains(stamp.secondsSinceYearOne) else { return nil }
        return stamp.date
    }

    /// Expires is on with a stored date the picker cannot show.
    var hasUnreadableExpiry: Bool { draft.expires && draft.expiryTime != nil && expiryPickerDate == nil }

    /// 0001-01-01 to 9999-12-31 23:59:59 UTC in seconds since year one: 3 652 059 days of the proleptic Gregorian
    /// calendar (the range of the XSD's `xs:dateTime` years KeePass writes).
    static let pickableSeconds: ClosedRange<Int64> = 0...(3_652_059 * 86_400 - 1)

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
        typedOver.forget(.standard(.password))
    }

    /// Done: applies the draft to the open vault. Returns true when the editor closes. On a refusal nothing is written;
    /// a draft made stale by another edit is reloaded from the vault, never written over it.
    func save(now: Date = .now) -> Bool {
        guard canSave else { return false }
        do throws(EntryDraftError) {
            try unlock.apply(draft, now: now)
            typedOver = TypedOver()
            closed()
            return true
        } catch {
            switch error {
            case .entryChanged(let uuid):
                guard let fresh = unlock.entryDraft(uuid) else {
                    notice = .gone
                    return false
                }
                draft = fresh
                typedOver = TypedOver()
                seededExpiry = false
                tagsText = Self.tagsText(fresh.tags)
                touched = false
                notice = .changedElsewhere
            case .edit(.unknownEntry), .edit(.unknownGroup):
                notice = .gone
            case .inRecycleBin:
                notice = .inRecycleBin
            case .edit, .invalid:
                notice = .notSaved
            }
            return false
        }
    }

    /// The way out of `.inRecycleBin`: an entry is restored, then Done is done again; for a new entry the user picks another
    /// group. Returns true when the editor closes.
    func leaveRecycleBin(now: Date = .now) -> Bool {
        // Answered: a notice from here on is a new one.
        notice = nil
        switch draft.target {
        case .existing(let uuid):
            do throws(PlaceRefusal) {
                restored = try PlaceNotice(restoring: .entry(uuid), in: unlock, now: now)
            } catch {
                notice = error == .gone ? .gone : .notSaved
                return false
            }
            defer { sayPlace() }
            return save(now: now)
        case .new:
            groupPicker = GroupPickerModel(name: nil, object: nil, unlock: unlock) { [weak self] group throws(PlaceRefusal) in
                guard let self, let database = unlock.database else { throw .gone }
                guard !unlock.isSaving else { throw .saving }
                if let problem = database.destinationProblem(group.group) { throw PlaceRefusal(problem) }
                draft.setGroup(group.group)
            }
            return false
        }
    }

    /// After the editor's own notice, never with it: one alert at a time.
    private func sayPlace() {
        guard notice == nil, let place = restored else { return }
        restored = nil
        tell(place)
    }

    static func tagsText(_ tags: [String]) -> String {
        tags.joined(separator: ", ")
    }
}
