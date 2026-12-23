// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit
import Testing
@testable import Kadbix

/// #254, `storage.save_on_leaving`: what the save on leaving the app does not take, or cannot (`LeavingSaveTests`).
@MainActor
@Suite("Save on leaving the app: edges", .timeLimit(.minutes(2)))
struct LeavingSaveEdgeTests {
    typealias Setup = AutoLockSaveTests.Setup

    @Test("An entry being typed is not saved; closed then, the next launch says that something was not")
    func draft() async throws {
        let setup = try await Setup()
        let root = try #require(setup.unlock.database?.root)
        let editor = GroupEditorModel(group: root, unlock: setup.unlock)
        editor.name = "Typed"
        setup.held.end(.success(SaveStateTests.landed))
        LeavingSaveTests.leave(setup)
        _ = await setup.session.leavingSave?.value
        #expect(setup.held.requests[0].database.root.name == "Edited")
        #expect(setup.recorded == .unsaved)
        LeavingSaveTests.comeBack(setup)
        #expect(setup.recorded == nil)
        #expect(setup.unlock.hasDraft, "still being typed")
        withExtendedLifetime(editor) {}
    }

    @Test("A vault without a row gets one; when it cannot, that is said once, not at each leaving", arguments: [true, false])
    func withoutARow(canBeListed: Bool) async throws {
        let setup = try await Setup()
        setup.session.vaults.remove(try #require(setup.session.row))
        if !canBeListed { try FileManager.default.removeItem(at: setup.url) }
        setup.held.end(.success(SaveStateTests.landed))
        var said = 0
        for _ in 1...3 {
            LeavingSaveTests.leave(setup)
            _ = await setup.session.leavingSave?.value
            LeavingSaveTests.comeBack(setup)
            said += setup.unlock.unreadFailures.count
            setup.unlock.saveFailureShown()
        }
        #expect(said == (canBeListed ? 0 : 1))
        #expect(setup.unlock.hasUnsavedChanges == !canBeListed)
        #expect(setup.session.vaults.library.records.count == (canBeListed ? 1 : 0))
    }

    // MARK: Real files

    @Test("KDBX 3.1: not tried on leaving, no alert; Not Saved says why, and the next launch or the lock tells of the loss")
    func kdbx31() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let url = sandbox.folder.appending(path: "Old.kdbx")
        try DatabaseOpenerTests.fixture("keepassxc-2.7.6/password.kdbx").write(to: url)
        let unlock = UnlockModel(backups: sandbox.folder.appending(path: "Backups"))
        let folder = sandbox.folder.appending(path: "Saves")
        let session = VaultSession(
            vaults: VaultsModelTests.patient(sandbox.store), unlock: unlock, journal: SaveJournal(folder: folder))
        session.picked(url)
        unlock.password = try DatabaseOpenerTests.password()
        await VaultSessionTests.unlockAndWait(session)
        try SaveStateTests.edit(unlock, "Edited")
        session.scenePhaseChanged(.background, at: LeavingSaveTests.clock)
        #expect(session.leavingSave == nil)
        #expect(SaveJournal(folder: folder).leftovers().map(\.ending) == [.unsaved])
        session.scenePhaseChanged(.active, at: LeavingSaveTests.clock)
        #expect(unlock.unreadFailures.isEmpty && unlock.hasUnsavedChanges && !unlock.canBeSaved)
        session.deviceLocked()
        #expect(await session.lockSave?.value == .failed(.serialization(.kdbx3RequiresUpgrade)))
        #expect(unlock.saveFailure != nil)
    }

    @Test("A real file: saved on leaving; then Lock discards only what came after")
    func discardAfterALeavingSave() async throws {
        let flow = try await SaveFlowTests.Flow()
        try flow.edit("Before leaving")
        flow.session.scenePhaseChanged(.background, at: LeavingSaveTests.clock)
        guard case .saved = await flow.session.leavingSave?.value else {
            Issue.record("not saved: \(String(describing: flow.unlock.saveFailure))")
            return
        }
        flow.session.scenePhaseChanged(.active, at: LeavingSaveTests.clock)
        #expect(flow.unlock.database?.root.name == "Before leaving")
        try flow.edit("After")
        flow.unlock.lock()
        #expect(try await flow.stored(at: flow.url) == "Before leaving")
        #expect(flow.unlock.saveFailure == nil)
    }
}
