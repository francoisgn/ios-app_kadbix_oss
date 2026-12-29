// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit
import Testing
@testable import Kadbix

/// #252: what a lock, a way back or leaving the app does at each step of an import, and what the button does. Nothing asked in
/// one visit of a vault acts in another (#300).
@MainActor
@Suite("Import: lock, back, leaving", .timeLimit(.minutes(2)))
struct ImportLeavingTests {
    typealias Setup = ImportSaveTests.Setup

    // MARK: Lock, back, leaving

    @Test("Lock, or the way back to My Vaults, before the import: the source is closed, the vault unchanged", arguments: [true, false])
    func lockAtPreview(locks: Bool) async throws {
        let setup = try await Setup()
        let flow = try await setup.preview()
        let state = setup.unlock.editState
        if locks { setup.session.deviceLocked() } else { setup.session.path = [] }
        #expect(setup.flow == nil)
        #expect(flow.source == nil && flow.password.isEmpty && flow.isClosed)
        #expect(setup.unlock.editState == state && setup.held.requests.isEmpty)
    }

    @Test("Lock while the source opens: the late answer brings nothing back")
    func lockWhileOpening() async throws {
        let setup = try await Setup()
        let (asked, answer) = (TestEvent(), TestEvent())
        let source = setup.source
        setup.imports.openSource = { _, _ in
            asked.signal()
            _ = await answer.wait()
            return .success(.inMemory(source))
        }
        setup.imports.start()
        setup.imports.picked(try setup.sandbox.file("Old.kdbx"))
        let flow = try #require(setup.flow)
        flow.open()
        #expect(await asked.wait())
        setup.session.deviceLocked()
        answer.signal()
        await flow.task?.value
        #expect(flow.source == nil && setup.flow == nil)
    }

    @Test("Lock while the import is being saved: the save goes on with the whole import, and nothing comes back on screen")
    func lockWhileSaving() async throws {
        let setup = try await Setup()
        let flow = try await setup.preview()
        flow.start()
        await setup.held.started()
        setup.session.deviceLocked()
        #expect(setup.flow == nil && setup.unlock.database == nil && flow.source == nil)
        #expect(setup.unlock.lateSave == .saving)
        let written = ImportFixture.allTitles(setup.held.requests.first?.database)
        #expect(Set(["One", "Two", "Three"]).isSubset(of: written))
        setup.held.end(.success(SaveStateTests.landed))
        await flow.task?.value
        #expect(setup.unlock.lateSave == .saved)
        #expect(setup.unlock.database == nil && setup.flow == nil)
    }

    @Test("Leaving the app: a typed password is forgotten; an opened source is closed and must be unlocked again, the choices are kept")
    func leaving() async throws {
        let setup = try await Setup()
        setup.imports.start()
        setup.imports.picked(try setup.sandbox.file("Old.kdbx"))
        let typing = try #require(setup.flow)
        typing.password = "typed"
        setup.session.scenePhaseChanged(.background)
        setup.session.scenePhaseChanged(.active)
        #expect(typing.password.isEmpty && typing.step == .source && setup.flow === typing)
        let flow = try await setup.preview()
        flow.groupName = "Mine"
        setup.session.scenePhaseChanged(.background)
        #expect(flow.source == nil && flow.step == .source && flow.problem == .closedOnLeaving)
        setup.session.scenePhaseChanged(.active)
        flow.password = "typed"
        flow.open()
        await flow.task?.value
        #expect(flow.canImport && flow.groupName == "Mine")
        #expect(setup.held.requests.isEmpty && !setup.unlock.hasUnsavedChanges)
    }

    @Test("Leaving the app during the save: it goes on and is checked, with the source closed")
    func leavingWhileSaving() async throws {
        let setup = try await Setup()
        setup.readsBack()
        let flow = try await setup.preview()
        flow.start()
        await setup.held.started()
        setup.session.scenePhaseChanged(.background)
        #expect(flow.source == nil && flow.step == .running(.saving))
        setup.held.end(.success(SaveStateTests.landed))
        await flow.task?.value
        guard case .ended(.imported) = flow.step else {
            Issue.record("\(flow.step)")
            return
        }
        #expect(setup.held.requests.count == 1)
    }

    // MARK: The button

    @Test("Unsaved changes: asked first; the picker comes once they are saved, not when that save fails")
    func unsavedChanges() async throws {
        let setup = try await Setup()
        try SaveStateTests.edit(setup.unlock, "Edited")
        setup.imports.start()
        #expect(setup.imports.askingToSave && !setup.imports.isPicking)
        setup.imports.askingToSave = false
        setup.imports.saveFirst()
        await setup.held.started()
        #expect(setup.imports.unavailable == .saving)
        setup.held.end(.failure(.access(.unavailable)))
        await setup.imports.savingFirst?.value
        #expect(!setup.imports.isPicking && setup.unlock.hasUnsavedChanges)
        setup.imports.saveFirst()
        await setup.held.started(2)
        setup.held.end(.success(SaveStateTests.landed))
        await setup.imports.savingFirst?.value
        #expect(setup.imports.isPicking)
        setup.session.deviceLocked()
        #expect(!setup.imports.isPicking && setup.imports.unavailable == .notEditable)
    }

    @Test("Off when the last save cannot work again, or when the top group's identifier is not its own")
    func unavailable() async throws {
        let setup = try await Setup()
        #expect(setup.imports.unavailable == nil)
        try SaveStateTests.edit(setup.unlock, "Edited")
        let save = Task { await setup.session.save() }
        await setup.held.started()
        setup.held.end(.failure(.conflict(found: ImportSaveTests.other)))
        _ = await save.value
        #expect(setup.imports.unavailable == .cannotSave)
        setup.imports.start()
        #expect(!setup.imports.askingToSave && !setup.imports.isPicking)
        let other = try await Setup()
        var vault = try #require(other.unlock.database)
        vault.root.groups.append(Group(uuid: vault.root.uuid, name: "Twin"))
        other.unlock.commit(vault)
        #expect(other.imports.unavailable == .notEditable)
    }

    @Test("The vault locked while the picker, or the question, was up: the late answer does nothing, in the vault opened again too",
          arguments: [true, false])
    func lateAnswer(locks: Bool) async throws {
        let setup = try await Setup()
        setup.imports.start()
        #expect(setup.imports.isPicking)
        if locks {
            setup.session.deviceLocked()
            await VaultSessionTests.unlockAndWait(setup.session)
        } else {
            setup.session.path = []
            setup.session.path = [.vault]
        }
        try #require(setup.unlock.database != nil)
        let file = setup.unlock.fileURL
        setup.session.pickedFile(try setup.sandbox.file("Old.kdbx"))
        #expect(setup.flow == nil)
        #expect(setup.unlock.fileURL == file && setup.unlock.database != nil, "nor does it open as a vault")
        try SaveStateTests.edit(setup.unlock, "Edited")
        setup.imports.saveFirst()
        await setup.imports.savingFirst?.value
        #expect(setup.held.requests.isEmpty && !setup.imports.isPicking)
    }

    @Test("An import that was closed no longer acts: not on the import that is up since, not on another save")
    func closedFlow() async throws {
        let setup = try await Setup()
        let old = try await setup.preview()
        setup.session.path = []
        setup.session.path = [.vault]
        let new = try await setup.preview()
        old.dismiss()
        #expect(setup.flow === new)
        old.start()
        old.password = "typed"
        old.open()
        await old.task?.value
        #expect(setup.held.requests.isEmpty && old.source == nil)
    }
}
