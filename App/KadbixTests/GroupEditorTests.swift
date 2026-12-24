// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit
import Testing
@testable import Kadbix

/// LOT-040 part 2: the group editor (name, notes, tags through LOT-014 `update`) and the editors' place in the
/// session (a sheet that never outlives the vault; an edit is not a new open).
@MainActor
@Suite("Group editor", .timeLimit(.minutes(1)))
struct GroupEditorTests {
    @Test("Done is enabled by a change; it renames the group in the open vault, marked not saved")
    func rename() async throws {
        let unlock = try await EntryEditorTests.opened()
        let root = try EntryEditorTests.outline(unlock)
        let group = try #require(unlock.group(root.id))
        let editor = GroupEditorModel(group: group, unlock: unlock)
        #expect(!editor.canSave)
        #expect(!editor.confirmsCancel)
        editor.tagsText = EntryEditorModel.tagsText(group.tagList.reversed())
        #expect(!editor.canSave, "tags compare as a set")
        editor.name = "Renamed"
        editor.notes = "Some notes"
        #expect(editor.canSave)
        #expect(editor.confirmsCancel)
        #expect(editor.save())
        #expect(try EntryEditorTests.outline(unlock).name == "Renamed")
        #expect(unlock.group(root.id)?.notes == "Some notes")
        #expect(unlock.hasUnsavedChanges)
        #expect(try EntryEditorTests.outline(unlock).entries == root.entries, "the group's entries stay")
    }

    @Test("A group renamed elsewhere first reloads the editor and is not written over")
    func staleGroup() async throws {
        let unlock = try await EntryEditorTests.opened()
        let id = try EntryEditorTests.outline(unlock).id
        let first = GroupEditorModel(group: try #require(unlock.group(id)), unlock: unlock)
        let second = GroupEditorModel(group: try #require(unlock.group(id)), unlock: unlock)
        first.name = "First"
        #expect(first.save())
        second.name = "Second"
        #expect(!second.save())
        #expect(second.notice == .changedElsewhere)
        #expect(second.name == "First")
        #expect(unlock.group(id)?.name == "First")
    }

    @Test("A group gone before Done (the vault locked) is said, and the editor closes")
    func goneGroup() async throws {
        let unlock = try await EntryEditorTests.opened()
        let id = try EntryEditorTests.outline(unlock).id
        let editor = GroupEditorModel(group: try #require(unlock.group(id)), unlock: unlock)
        editor.name = "Renamed"
        unlock.lock()
        #expect(!editor.save())
        #expect(editor.notice == .gone)
    }

    @Test("The session opens the new-entry and group editors, and locking drops them")
    func sessionEditors() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let session = try VaultSessionTests.session(sandbox)
        session.picked(try sandbox.file("A.kdbx"))
        await VaultSessionTests.unlockAndWait(session)
        guard case .opened(let outline) = session.unlock.phase else { Issue.record("not opened"); return }
        session.newEntry(in: outline.id)
        guard case .newEntry(let model) = session.editor else { Issue.record("no new-entry editor"); return }
        #expect(model.isNew)
        session.editGroup(outline.id)
        guard case .group = session.editor else { Issue.record("no group editor"); return }
        session.deviceLocked()
        #expect(session.editor == nil)
        session.newEntry(in: outline.id)
        #expect(session.editor == nil, "no editor on a locked vault")
        #expect(session.entryEditor(UUID()) == nil)
    }

    @Test("An edit is not a new open: the vault's row keeps its last-opened date")
    func editIsNotAnOpen() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let session = try VaultSessionTests.session(sandbox)
        session.picked(try sandbox.file("A.kdbx"))
        await VaultSessionTests.unlockAndWait(session)
        let opened = try #require(session.vaults.library.records.first?.lastOpened)
        guard case .opened(let outline) = session.unlock.phase else { Issue.record("not opened"); return }
        session.editGroup(outline.id)
        guard case .group(let editor) = session.editor else { Issue.record("no group editor"); return }
        editor.name = "Renamed"
        #expect(editor.save())
        session.unlockChanged()  // what RootView's onChange(of: phase) does after the edit
        #expect(session.vaults.library.records.first?.lastOpened == opened)
        #expect(session.vaults.library.records.count == 1)
    }
}
