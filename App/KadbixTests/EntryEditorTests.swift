// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit
import Testing
@testable import Kadbix

/// LOT-040 part 2: the entry editor's state (docs/lots/LOT-040-edit-screens.md). Done only with a change that can be
/// written; Cancel asks only when something would be lost; a stale draft reloads and never overwrites; edits stay in
/// memory, marked as not saved, until the vault locks.
@MainActor
@Suite("Entry editor", .timeLimit(.minutes(1)))
struct EntryEditorTests {
    /// The KeePassXC fixture, opened in an unlock model.
    static func opened() async throws -> UnlockModel {
        let database = try EntryDetailTests.database()
        let unlock = UnlockModel { _, _ in .success(.inMemory(database)) }
        unlock.choose(URL(filePath: "/x/password.kdbx"))
        unlock.unlock()
        await unlock.openTask?.value
        return unlock
    }

    static func outline(_ unlock: UnlockModel) throws -> DatabaseOutline {
        guard case .opened(let outline) = unlock.phase else { throw EditorTestError.notOpened }
        return outline
    }

    static func sampleLogin(_ unlock: UnlockModel) throws -> UUID {
        try #require(try outline(unlock).entries.first { $0.title == "Sample login" }).id
    }

    static func editor(_ unlock: UnlockModel) throws -> EntryEditorModel {
        EntryEditorModel(draft: try #require(unlock.entryDraft(try sampleLogin(unlock))), unlock: unlock)
    }

    enum EditorTestError: Error { case notOpened }

    @Test("Done is disabled until something changes, and again when the change is set back; Cancel asks only then")
    func doneAndCancel() async throws {
        let editor = try Self.editor(try await Self.opened())
        #expect(!editor.canSave)
        #expect(!editor.confirmsCancel)
        #expect(!editor.isNew)
        let title = editor.draft.title.text
        editor.draft.title.text = "Renamed"
        #expect(editor.canSave)
        #expect(editor.confirmsCancel)
        editor.draft.title.text = title
        #expect(!editor.canSave)
        #expect(!editor.confirmsCancel)
    }

    @Test("A custom field without a name, or with a standard name, shows its issue and keeps Done disabled")
    func customFieldIssues() async throws {
        let editor = try Self.editor(try await Self.opened())
        editor.addCustomField()
        let added = try #require(editor.draft.customFields.last)
        #expect(editor.issues(forCustomField: added.id) == [.emptyKey(added.id)])
        #expect(!editor.canSave)
        #expect(editor.confirmsCancel, "an added field is a change")
        editor.draft.customFields[editor.draft.customFields.count - 1].key = "Password"
        #expect(editor.issues(forCustomField: added.id) == [.reservedKey(added.id)])
        editor.draft.customFields[editor.draft.customFields.count - 1].key = "PIN"
        #expect(editor.issues.isEmpty)
        #expect(editor.canSave)
        editor.removeCustomFields(at: IndexSet(integer: editor.draft.customFields.count - 1))
        #expect(!editor.canSave, "removing the added field sets the draft back")
    }

    @Test("Done writes the edit to the open vault: the outline shows it, the vault is marked not saved")
    func saveApplies() async throws {
        let unlock = try await Self.opened()
        let id = try Self.sampleLogin(unlock)
        #expect(!unlock.hasUnsavedChanges)
        let editor = try Self.editor(unlock)
        editor.draft.title.text = "Renamed"
        editor.tagsText = "work; bank,"
        editor.usePassword("generated-value")
        #expect(editor.save())
        #expect(unlock.hasUnsavedChanges)
        #expect(try Self.outline(unlock).entry(id)?.title == "Renamed")
        let stored = try #require(unlock.database?.entry(id))
        #expect(stored.field("Password")?.value.text == "generated-value")
        #expect(Set(stored.tagList) == ["work", "bank"])
        #expect(stored.history.count >= 1, "LOT-014 update keeps the previous state")
    }

    @Test("Locking drops the unsaved edits: the next open reads the file again")
    func lockDropsEdits() async throws {
        let unlock = try await Self.opened()
        let id = try Self.sampleLogin(unlock)
        let editor = try Self.editor(unlock)
        editor.draft.title.text = "Renamed"
        #expect(editor.save())
        unlock.lock()
        #expect(unlock.database == nil)
        #expect(!unlock.hasUnsavedChanges)
        unlock.unlock()
        await unlock.openTask?.value
        #expect(try Self.outline(unlock).entry(id)?.title == "Sample login")
    }

    @Test("A draft made stale by another edit is reloaded with a notice, and never written over it")
    func staleDraftReloads() async throws {
        let unlock = try await Self.opened()
        let id = try Self.sampleLogin(unlock)
        let first = try Self.editor(unlock)
        let second = try Self.editor(unlock)
        first.draft.title.text = "First"
        #expect(first.save())
        second.draft.title.text = "Second"
        #expect(!second.save())
        #expect(second.notice == .changedElsewhere)
        #expect(second.notice?.closesEditor == false)
        #expect(second.draft.title.text == "First", "reloaded from the vault")
        #expect(try Self.outline(unlock).entry(id)?.title == "First")
    }

    @Test("An entry gone before Done (the vault locked) is said, and the editor closes")
    func goneEntry() async throws {
        let unlock = try await Self.opened()
        let editor = try Self.editor(unlock)
        editor.draft.title.text = "Renamed"
        unlock.lock()
        #expect(!editor.save())
        #expect(editor.notice == .gone)
        #expect(editor.notice?.closesEditor == true)
    }

    @Test("A new entry starts blank in its group, cannot be saved blank, and is added once saved")
    func newEntry() async throws {
        let unlock = try await Self.opened()
        let root = try Self.outline(unlock).id
        let draft = try #require(unlock.newEntryDraft(in: root))
        let editor = EntryEditorModel(draft: draft, unlock: unlock)
        #expect(editor.isNew)
        #expect(editor.draft.password.text.isEmpty, "#206: a new entry starts with an empty password")
        #expect(!editor.canSave)
        editor.draft.title.text = "New login"
        #expect(editor.save())
        #expect(try Self.outline(unlock).entries.contains { $0.title == "New login" })
        #expect(unlock.hasUnsavedChanges)
    }

    @Test("Tags: typed text splits on commas and semicolons; the same tags in another order are no change")
    func tags() async throws {
        let unlock = try await Self.opened()
        let editor = try Self.editor(unlock)
        let tags = editor.draft.tags
        editor.tagsText = "a, b;"
        #expect(editor.draft.tags == ["a", "b"])
        editor.tagsText = tags.reversed().joined(separator: "; ")
        #expect(Set(editor.draft.tags) == Set(tags))
        #expect(!editor.canSave)
    }

    @Test("Expires on with no date seeds now, so the draft stays valid; off again takes the seeded date back")
    func expiry() async throws {
        let unlock = try await Self.opened()
        let root = try Self.outline(unlock).id
        let editor = EntryEditorModel(draft: try #require(unlock.newEntryDraft(in: root)), unlock: unlock)
        let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
        editor.setExpires(true, now: now)
        #expect(editor.draft.expiryTime == KDBXTimestamp(now))
        #expect(editor.issues.isEmpty)
        editor.setExpires(false)
        #expect(editor.draft.expiryTime == nil, "the date was only seeded")
        #expect(!editor.canSave, "on then off is no change (review of #211)")
    }

    @Test("Expires off keeps a date the entry had; on again shows it")
    func expiryKeepsStoredDate() async throws {
        let unlock = try await Self.opened()
        let editor = try Self.editor(unlock)
        let date = KDBXTimestamp(Date(timeIntervalSinceReferenceDate: 900_000_000))
        editor.setExpires(true)
        editor.draft.expiryTime = date
        #expect(editor.save())
        let again = try Self.editor(unlock)
        again.setExpires(false)
        #expect(again.draft.expiryTime == date)
        again.setExpires(true)
        #expect(again.draft.expiryTime == date)
    }
}
