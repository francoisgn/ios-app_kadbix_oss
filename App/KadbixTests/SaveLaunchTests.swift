// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit
import Testing
@testable import Kadbix

/// #286 and #254: what the user is told when the app was closed before a save ended, or before its end was shown. A launch
/// is a new session on the same folders.
@MainActor
@Suite("Saves cut short", .timeLimit(.minutes(2)))
struct SaveLaunchTests {
    typealias Setup = AutoLockSaveTests.Setup

    static func relaunch(_ setup: Setup) -> VaultSession {
        let session = VaultSession(
            vaults: VaultsModelTests.patient(setup.sandbox.store), unlock: UnlockModel { _, _ in .failure(.cancelled) },
            journal: SaveJournal(folder: setup.journalFolder))
        session.scenePhaseChanged(.active)
        return session
    }

    @Test("Closed during a save, locked or not: the next launch says that its end is not known, once",
          arguments: [true, false])
    func closedDuringASave(locked: Bool) async throws {
        let setup = try await Setup()
        let row = try #require(setup.session.row)
        if locked { setup.session.deviceLocked() } else { setup.session.startSave() }
        await setup.held.started()
        let next = Self.relaunch(setup)
        let failure = try #require(next.unlock.saveFailure)
        #expect(failure.problem == .interrupted)
        #expect(failure.vault == "Family" && failure.row == row && failure.lockedMeanwhile)
        #expect(failure.date != nil)
        // Not read yet: said again.
        #expect(Self.relaunch(setup).unlock.saveFailure != nil)
        next.unlock.saveFailureShown()
        #expect(next.unlock.saveFailure == nil)
        #expect(Self.relaunch(setup).unlock.saveFailure == nil)
        setup.held.end(.success(SaveStateTests.landed))
        _ = await setup.session.lockSave?.value
    }

    @Test("Closed after a save that did not land and before its alert was read: said with its reason")
    func closedBeforeTheAlert() async throws {
        let setup = try await Setup()
        setup.held.end(.failure(.replace(.noSpace)))
        setup.session.deviceLocked()
        _ = await setup.session.lockSave?.value
        #expect(Self.relaunch(setup).unlock.saveFailure?.problem == .write(.replace(.noSpace)))
        setup.unlock.saveFailureShown()
        #expect(Self.relaunch(setup).unlock.saveFailure == nil)
    }

    @Test("A save that ended in front of the user leaves nothing; nor does the one they stopped")
    func announced() async throws {
        let setup = try await Setup()
        let save = Task { await setup.session.save() }
        await setup.held.started()
        setup.unlock.stopSaving()
        #expect(await save.value == .stopped)
        #expect(setup.recorded == nil)
        setup.held.end(.success(SaveStateTests.landed))
        setup.held.end(.success(SaveStateTests.landed))
        await setup.session.save()
        #expect(!setup.unlock.hasUnsavedChanges)
        #expect(setup.recorded == nil)
    }

    @Test("Landed after the lock: kept until the unlock screen shows it, at once or at the next launch; never an alert")
    func landedUnseen() async throws {
        let setup = try await Setup()
        setup.held.end(.success(SaveStateTests.landed))
        setup.session.scenePhaseChanged(.background)
        setup.session.deviceLocked()
        _ = await setup.session.lockSave?.value
        setup.unlock.lateSaveShown()
        #expect(setup.recorded == .saved, "in the background nobody sees the screen")
        let next = Self.relaunch(setup)
        #expect(next.unlock.saveFailure == nil)
        await next.open(try #require(next.vaults.library.records.first))
        #expect(next.unlock.lateSave == .saved)
        next.unlock.lateSaveShown()
        #expect(setup.recorded == nil)
    }

    @Test("Landed in the background with the vault still open: back in time, Not Saved is gone, nothing more to say")
    func landedInTheBackground() async throws {
        let setup = try await Setup()
        let save = Task { await setup.session.save() }
        await setup.held.started()
        setup.session.scenePhaseChanged(.background, at: AutoLockSaveTests.clock)
        setup.held.end(.success(SaveStateTests.landed))
        _ = await save.value
        #expect(setup.recorded == .saved)
        setup.session.scenePhaseChanged(.active, at: AutoLockSaveTests.clock)
        #expect(setup.recorded == nil)
        #expect(setup.unlock.lateSave == nil)
    }

    @Test("Landed in the background, back after the delay: the vault locks, and the unlock screen says that they were saved")
    func landedThenLocked() async throws {
        let setup = try await Setup()
        let save = Task { await setup.session.save() }
        await setup.held.started()
        setup.session.scenePhaseChanged(.background, at: AutoLockSaveTests.clock)
        setup.held.end(.success(SaveStateTests.landed))
        _ = await save.value
        setup.session.scenePhaseChanged(.active, at: AutoLockSaveTests.clock.advanced(by: AutoLock.passwordDelay))
        #expect(setup.unlock.phase == .locked)
        #expect(setup.unlock.lateSave == .saved)
    }

    // MARK: Closed before any save (#254: the delay runs out while the app is suspended)

    @Test("Closed in the background with unsaved changes: the next launch says so; back in time, nothing is left")
    func closedWithUnsavedChanges() async throws {
        let setup = try await Setup()
        setup.session.scenePhaseChanged(.background, at: AutoLockSaveTests.clock)
        #expect(Self.relaunch(setup).unlock.saveFailure?.problem == .leftUnsaved)
        setup.session.scenePhaseChanged(.active, at: AutoLockSaveTests.clock)
        #expect(setup.recorded == nil)
        #expect(setup.unlock.hasUnsavedChanges)
    }

    @Test("Back after the delay: the record is now the save's own")
    func lockedOnReturn() async throws {
        let setup = try await Setup()
        setup.comeBack(after: AutoLock.passwordDelay)
        #expect(setup.recorded == .underway)
        setup.held.end(.success(SaveStateTests.landed))
        _ = await setup.session.lockSave?.value
        #expect(setup.recorded == .saved)
        setup.unlock.lateSaveShown()
        #expect(setup.recorded == nil)
    }

    @Test("In the background after a failure: its reason stays until it was read, and a file left in doubt stays in doubt",
          arguments: [true, false])
    func backgroundAfterAFailure(read: Bool) async throws {
        let setup = try await Setup()
        setup.held.end(.failure(.readBack(.unreadable(.unavailable))))
        await setup.session.save()
        if read { setup.unlock.saveFailureShown() }
        setup.session.scenePhaseChanged(.background)
        #expect(setup.recorded == .notConfirmed)
    }

    @Test("The file was left in doubt, then the lock tries again: a conflict may be with our own write, so the doubt is what is said",
          arguments: [VaultWriteError.readBack(.unreadable(.unavailable)), .readBack(.mismatch(previousIntact: false))])
    func lockAfterADoubt(error: VaultWriteError) async throws {
        let setup = try await Setup()
        setup.held.end(.failure(error))
        await setup.session.save()
        setup.session.deviceLocked()
        // Closed during this try: "the file is whole" is not known here.
        #expect(setup.recorded == SaveJournal.Ending(.write(error)))
        setup.held.end(.failure(.conflict(found: SaveMessageTests.fingerprint)))
        _ = await setup.session.lockSave?.value
        #expect(setup.unlock.saveFailure.map { SaveJournal.Ending($0.problem) } == SaveJournal.Ending(.write(error)))
        #expect(setup.recorded == SaveJournal.Ending(.write(error)))
    }

    @Test("Nothing unsaved in the background: nothing recorded")
    func nothingUnsaved() async throws {
        let setup = try await Setup()
        setup.unlock.lock()
        await VaultSessionTests.unlockAndWait(setup.session)
        setup.session.scenePhaseChanged(.background)
        #expect(setup.recorded == nil)
    }

    // MARK: Rows

    @Test("A row removed takes its record with it, during its save too")
    func removedRow() async throws {
        let setup = try await Setup()
        setup.session.deviceLocked()
        await setup.held.started()
        setup.session.vaults.remove(try #require(setup.session.row))
        #expect(setup.recorded == nil)
        setup.held.end(.failure(.replace(.noSpace)))
        _ = await setup.session.lockSave?.value
        #expect(setup.recorded == nil)
    }

    @Test("The list cannot be read at this launch: nothing is said and the record is kept for the next one")
    func unreadableList() async throws {
        let setup = try await Setup()
        setup.session.scenePhaseChanged(.background)
        let path = setup.sandbox.store.file.path(percentEncoded: false)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: path)
        #expect(Self.relaunch(setup).unlock.saveFailure == nil)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: path)
        #expect(Self.relaunch(setup).unlock.saveFailure?.problem == .leftUnsaved)
    }

    @Test("Two vaults: one alert at a time, the latest first; the other when the user comes back")
    func twoVaults() async throws {
        let setup = try await Setup()
        let row = try #require(setup.session.row)
        let other = try setup.session.vaults.recordOpened(setup.sandbox.file("Work.kdbx"))
        let journal = SaveJournal(folder: setup.journalFolder)
        journal.write(.timeUp, for: other, at: Date(timeIntervalSinceReferenceDate: 1))
        journal.write(.underway, for: row, at: Date(timeIntervalSinceReferenceDate: 2))
        let next = Self.relaunch(setup)
        #expect(next.unlock.saveFailure?.vault == "Family")
        next.unlock.saveFailureShown()
        next.scenePhaseChanged(.active)
        #expect(next.unlock.saveFailure?.vault == "Work")
        #expect(next.unlock.saveFailure?.problem == .timeUp)
    }

    @Test("The app's own session records in the app's folder")
    func wiring() {
        let session = VaultSession.app()
        #expect(session.unlock.journal === SaveJournal.app && session.vaults.journal === SaveJournal.app)
    }

    // MARK: An editor left open (#254)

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
