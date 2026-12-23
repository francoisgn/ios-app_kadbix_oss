// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit
import Observation
import Testing
@testable import Kadbix

/// Review of #211: an edit that keeps the title must still reach the entry's screen (the outline then stays equal),
/// a group editor refuses text the file cannot store (#212) and compares text by bytes, and an open vault is not
/// reopened over its edits.
@MainActor
@Suite("Edit refresh and group checks", .timeLimit(.minutes(1)))
struct EditRefreshTests {
    /// Set from the observation callback, which may run off the main actor.
    final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var _value = false
        var value: Bool { lock.withLock { _value } }
        func set() { lock.withLock { _value = true } }
    }

    @Test("A password-only edit notifies the entry screen, which then shows the new password")
    func passwordOnlyEditNotifies() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let database = try EntryDetailTests.database()
        let session = VaultSession(
            vaults: VaultsModelTests.patient(sandbox.store), unlock: UnlockModel { _, _ in .success(.inMemory(database)) })
        session.picked(try sandbox.file("A.kdbx"))
        await VaultSessionTests.unlockAndWait(session)
        let id = try EntryEditorTests.sampleLogin(session.unlock)
        let before = try #require(session.entryDetail(id))
        let flag = Flag()
        withObservationTracking { _ = session.entryDetail(id) } onChange: { flag.set() }
        let editor = try #require(session.entryEditor(id))
        editor.draft.password.text = "changed-only-the-password"
        #expect(editor.save())
        #expect(flag.value, "observers of the entry screen are told")
        let after = try #require(session.entryDetail(id))
        #expect(after.title == before.title)
        #expect(after.fields.first { $0.key == "Password" }?.text == "changed-only-the-password")
    }

    @Test("A group name the file cannot store is shown and refused; nothing is written (#212)")
    func unwritableGroupName() async throws {
        let unlock = try await EntryEditorTests.opened()
        let id = try EntryEditorTests.outline(unlock).id
        let editor = GroupEditorModel(group: try #require(unlock.group(id)), unlock: unlock)
        editor.name = "Bad\u{0}name"
        editor.tagsText = "ok, bad\u{B}"
        #expect(editor.unwritableFields == [.name, .tags])
        #expect(editor.hasChanges)
        #expect(!editor.canSave)
        #expect(!editor.save())
        #expect(!unlock.hasUnsavedChanges)
        #expect(unlock.group(id)?.unwritableFields.isEmpty == true)
    }

    @Test("Group text compares by bytes: another Unicode form of the same name is a change")
    func groupBytes() async throws {
        let unlock = try await EntryEditorTests.opened()
        let id = try EntryEditorTests.outline(unlock).id
        let first = GroupEditorModel(group: try #require(unlock.group(id)), unlock: unlock)
        first.name = "Caf\u{E9}"
        #expect(first.save())
        let second = GroupEditorModel(group: try #require(unlock.group(id)), unlock: unlock)
        second.name = "Cafe\u{301}"
        #expect(second.name == "Caf\u{E9}", "equal as Swift strings")
        #expect(second.hasChanges, "different bytes")
    }

    @Test("Unlock while the vault is open does nothing: its edits stay")
    func unlockWhileOpen() async throws {
        let unlock = try await EntryEditorTests.opened()
        let editor = try EntryEditorTests.editor(unlock)
        editor.draft.title.text = "Renamed"
        #expect(editor.save())
        let opens = unlock.opens
        unlock.unlock()
        await unlock.openTask?.value
        #expect(unlock.opens == opens)
        #expect(unlock.hasUnsavedChanges)
        #expect(unlock.revision == 1)
    }
}
