// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit
import Testing
@testable import Kadbix

/// #254: a vault that locks by itself while an editor is open. What was not confirmed with Done is lost, and that is said.
@MainActor
@Suite("Unfinished edit", .timeLimit(.minutes(2)))
struct UnfinishedEditTests {
    typealias Setup = AutoLockSaveTests.Setup

    @Test("Locked by itself with an entry being typed: what was not confirmed is lost, and that is said until the vault opens")
    func draft() async throws {
        let setup = try await Setup()
        let group = try #require(setup.unlock.database?.root.uuid)
        setup.session.newEntry(in: group)
        guard case .newEntry(let editor)? = setup.session.editor else {
            Issue.record("no editor")
            return
        }
        editor.draft.title.text = "Typed"
        let entries = setup.unlock.database?.root.entries.count
        setup.held.end(.success(SaveStateTests.landed))
        setup.session.deviceLocked()
        #expect(setup.session.editor == nil)
        #expect(setup.unlock.draftLost)
        _ = await setup.session.lockSave?.value
        #expect(setup.held.requests.first?.database.root.entries.count == entries, "nothing is saved that was not confirmed")
        setup.session.deviceLocked()
        #expect(setup.unlock.draftLost, "locked again before it was read")
        await VaultSessionTests.unlockAndWait(setup.session)
        #expect(!setup.unlock.draftLost)
    }

    @Test("An editor without a change, or finished, or cancelled: nothing to say", arguments: ["untouched", "done", "cancelled"])
    func noDraft(state: String) async throws {
        let setup = try await Setup()
        let root = try #require(setup.unlock.database?.root)
        let editor = GroupEditorModel(group: root, unlock: setup.unlock)
        if state != "untouched" { editor.name = "Typed" }
        if state == "done" { #expect(editor.save()) }
        if state == "cancelled" { editor.closed() }
        setup.session.deviceLocked()
        #expect(!setup.unlock.draftLost)
        withExtendedLifetime(editor) {}
    }

    @Test("The entry editor too: finished, it has nothing to lose")
    func entryDone() async throws {
        let setup = try await Setup()
        let group = try #require(setup.unlock.database?.root.uuid)
        let draft = try #require(setup.unlock.newEntryDraft(in: group))
        let editor = EntryEditorModel(draft: draft, unlock: setup.unlock)
        editor.draft.title.text = "Typed"
        #expect(setup.unlock.hasDraft)
        #expect(editor.save())
        #expect(!setup.unlock.hasDraft)
        withExtendedLifetime(editor) {}
    }

    @Test("Both editors tell their model that they close, by Cancel too (source scan: SwiftUI may keep the model a while)")
    func editorsClose() throws {
        for name in ["EntryEditorView", "GroupEditorView"] {
            let text = try String(contentsOf: DesignSystemTests.app.appending(path: "Kadbix/Views/\(name).swift"), encoding: .utf8)
            #expect(text.contains("close: { model.closed(); close() })"), "\(name)")
        }
    }

    @Test("Closed in the background with only an unfinished editor: said at the next launch too")
    func closedWithADraft() async throws {
        let setup = try await Setup()
        setup.unlock.lock()
        await VaultSessionTests.unlockAndWait(setup.session)
        let editor = GroupEditorModel(group: try #require(setup.unlock.database?.root), unlock: setup.unlock)
        editor.name = "Typed"
        setup.session.scenePhaseChanged(.background)
        #expect(setup.recorded == .unsaved)
        withExtendedLifetime(editor) {}
    }
}
