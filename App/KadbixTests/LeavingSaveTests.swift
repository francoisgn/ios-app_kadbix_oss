// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit
import Testing
@testable import Kadbix

/// #254, docs/DECISIONS.md `storage.save_on_leaving`: unsaved changes are also saved each time the app goes to the background.
/// The vault stays open: only the delay or the device locks it.
@MainActor
@Suite("Save on leaving the app", .timeLimit(.minutes(2)))
struct LeavingSaveTests {
    typealias Setup = AutoLockSaveTests.Setup
    typealias Problem = UnlockModel.SaveProblem
    static let clock = AutoLockSaveTests.clock

    static func leave(_ setup: Setup) { setup.session.scenePhaseChanged(.background, at: clock) }
    /// Back within the delay, unless `delay` says otherwise.
    static func comeBack(_ setup: Setup, after delay: Duration = .seconds(1)) {
        setup.session.scenePhaseChanged(.active, at: clock.advanced(by: delay))
    }

    @Test("In the background with unsaved changes: saved, with its own background time; back in time, the vault is open and saved")
    func savesAndStaysOpen() async throws {
        var began = 0
        let setup = try await Setup(keepRunning: { _ in began += 1; return {} })
        let unlock = setup.unlock
        Self.leave(setup)
        #expect(began == 1, "asked for before the turn ends")
        let save = try #require(setup.session.leavingSave)
        #expect(setup.session.isOpened && unlock.isSaving)
        #expect(setup.recorded == .underway)
        await setup.held.started()
        #expect(try #require(setup.held.requests.first).database.root.name == "Edited")
        setup.held.end(.success(SaveStateTests.landed))
        #expect(await save.value == .saved(setup.url))
        #expect(setup.recorded == .saved)
        Self.comeBack(setup)
        #expect(setup.session.isOpened)
        #expect(!unlock.hasUnsavedChanges && !unlock.isSaving, "neither Not Saved nor Save")
        #expect(unlock.saveFailure == nil && unlock.lateSave == nil)
        #expect(setup.recorded == nil)
        try SaveStateTests.edit(unlock, "More")
        #expect(unlock.hasUnsavedChanges)
    }

    @Test("Control Center and the app switcher do not save, nor does a vault without unsaved changes; one try for each leaving")
    func onlyOnLeaving() async throws {
        let setup = try await Setup()
        setup.session.scenePhaseChanged(.inactive, at: Self.clock)
        setup.session.scenePhaseChanged(.active, at: Self.clock)
        #expect(setup.session.leavingSave == nil)
        setup.held.end(.failure(.access(.unavailable)))
        Self.leave(setup)
        _ = await setup.session.leavingSave?.value
        setup.session.scenePhaseChanged(.inactive, at: Self.clock)
        Self.leave(setup)
        for _ in 0..<100 { await Task.yield() }
        #expect(setup.held.requests.count == 1, "it did not come back")
        Self.comeBack(setup)
        setup.unlock.lock()
        await VaultSessionTests.unlockAndWait(setup.session)
        Self.leave(setup)
        for _ in 0..<100 { await Task.yield() }
        #expect(setup.held.requests.count == 1)
    }

    @Test("The vault locks while that save runs: no second save, and the unlock screen says how it ends",
          arguments: AutoLockSaveTests.Trigger.allCases)
    func lockedMeanwhile(trigger: AutoLockSaveTests.Trigger) async throws {
        let setup = try await Setup()
        Self.leave(setup)
        await setup.held.started()
        switch trigger {
        case .deviceLock: setup.session.deviceLocked()
        case .delay: Self.comeBack(setup, after: AutoLock.passwordDelay)
        }
        #expect(setup.unlock.phase == .locked && setup.unlock.database == nil)
        #expect(setup.session.lockSave == nil)
        #expect(setup.unlock.lateSave == .saving)
        setup.held.end(.success(SaveStateTests.landed))
        _ = await setup.session.leavingSave?.value
        #expect(setup.unlock.lateSave == .saved)
        #expect(setup.held.requests.count == 1)
    }

    @Test("An earlier save on leaving is not announced as the end of the one that runs when the vault locks")
    func noStaleAnnouncement() async throws {
        let setup = try await Setup()
        setup.held.end(.success(SaveStateTests.landed))
        Self.leave(setup)
        _ = await setup.session.leavingSave?.value
        Self.comeBack(setup)
        try SaveStateTests.edit(setup.unlock, "Later")
        let log = EventLog()
        setup.session.announce = { log.add($0) }
        let save = Task { await setup.session.save() }
        await setup.held.started(2)
        setup.session.deviceLocked()
        for _ in 0..<200 { await Task.yield() }
        #expect(log.events.isEmpty)
        setup.held.end(.success(SaveStateTests.landed))
        _ = await save.value
    }

    @Test("Left during the user's own save: that one goes on. Left just after Stop: a new save takes the changes")
    func besideTheUsersSave() async throws {
        let setup = try await Setup()
        let first = Task { await setup.session.save() }
        await setup.held.started()
        Self.leave(setup)
        #expect(setup.session.leavingSave == nil)
        Self.comeBack(setup)
        setup.unlock.stopSaving()
        Self.leave(setup)
        let second = try #require(setup.session.leavingSave)
        _ = await first.value
        #expect(setup.unlock.isSaving, "the stopped one does not end the new one")
        await setup.held.started(2)
        setup.held.end(.success(SaveStateTests.landed))
        setup.held.end(.success(SaveStateTests.landed))
        #expect(await second.value == .saved(setup.url))
        #expect(!setup.unlock.hasUnsavedChanges && !setup.unlock.isSaving)
    }

    @Test("It fails: said once when the user is back, with the changes still here; the same failure is not said at each return",
          arguments: [VaultWriteError.conflict(found: SaveMessageTests.fingerprint), .access(.unavailable)])
    func saidOnce(error: VaultWriteError) async throws {
        let setup = try await Setup()
        for turn in 1...3 {
            setup.held.end(.failure(error))
            Self.leave(setup)
            _ = await setup.session.leavingSave?.value
            #expect(setup.recorded == SaveJournal.Ending(.write(error)), "if iOS closes the app now")
            Self.comeBack(setup)
            #expect(setup.unlock.hasUnsavedChanges && setup.session.isOpened)
            if turn == 1 {
                #expect(setup.unlock.saveFailure?.problem == .write(error))
                #expect(setup.unlock.saveFailure?.lockedMeanwhile == false)
                setup.unlock.saveFailureShown()
            }
            #expect(setup.unlock.unreadFailures.isEmpty, "turn \(turn)")
            #expect(setup.recorded == nil)
        }
        setup.held.end(.failure(.replace(.noSpace)))
        Self.leave(setup)
        _ = await setup.session.leavingSave?.value
        #expect(setup.unlock.saveFailure?.problem == .write(.replace(.noSpace)), "another reason is news")
        setup.unlock.saveFailureShown()
        // Lost with the lock: said, heard before or not.
        setup.held.end(.failure(error))
        setup.session.deviceLocked()
        _ = await setup.session.lockSave?.value
        #expect(setup.unlock.saveFailure?.problem == .write(error))
        #expect(setup.unlock.saveFailure?.lockedMeanwhile == true)
    }

    @Test("Heard before, then the vault locks during the try: said, since the changes are now lost")
    func lostAfterItWasHeard() async throws {
        let setup = try await Setup()
        setup.held.end(.failure(.access(.unavailable)))
        await setup.session.save()
        setup.unlock.saveFailureShown()
        Self.leave(setup)
        setup.session.deviceLocked()
        setup.held.end(.failure(.access(.unavailable)))
        _ = await setup.session.leavingSave?.value
        #expect(setup.unlock.saveFailure?.lockedMeanwhile == true)
    }

    @Test("Not read before leaving again: said once, not once per try")
    func unreadStaysOne() async throws {
        let setup = try await Setup()
        for _ in 1...3 {
            setup.held.end(.failure(.access(.unavailable)))
            Self.leave(setup)
            _ = await setup.session.leavingSave?.value
            Self.comeBack(setup)
        }
        #expect(setup.unlock.unreadFailures.count == 1)
    }

    @Test("What was said of changes since saved does not silence the next failure")
    func newsAgainOnceSaved() async throws {
        let setup = try await Setup()
        for _ in 1...2 {
            setup.held.end(.failure(.access(.unavailable)))
            Self.leave(setup)
            _ = await setup.session.leavingSave?.value
            Self.comeBack(setup)
            #expect(setup.unlock.saveFailure != nil)
            setup.unlock.saveFailureShown()
            setup.held.end(.success(SaveStateTests.landed))
            await setup.session.save()
            try SaveStateTests.edit(setup.unlock, "Later")
        }
    }

    @Test("A doubt about the file that was read, then a conflict on leaving: not said as another program's change")
    func afterADoubt() async throws {
        let setup = try await Setup()
        setup.held.end(.failure(.readBack(.unreadable(.unavailable))))
        await setup.session.save()
        setup.unlock.saveFailureShown()
        setup.held.end(.failure(.conflict(found: SaveMessageTests.fingerprint)))
        Self.leave(setup)
        _ = await setup.session.leavingSave?.value
        #expect(setup.recorded == .notConfirmed)
        Self.comeBack(setup)
        #expect(setup.unlock.unreadFailures.isEmpty)
        #expect(setup.unlock.nextSaveWouldFail, "Not Saved says to copy by hand")
    }

    @Test("iOS ends the background time before the replace: nothing written, the changes still here, and it is said")
    func timeUp() async throws {
        var expire: (@MainActor @Sendable () -> Void)?
        let setup = try await Setup(keepRunning: { expire = $0; return {} })
        Self.leave(setup)
        await setup.held.started()
        expire?()
        #expect(await setup.session.leavingSave?.value == .timeUp)
        #expect(try !#require(setup.held.controls.first).beginReplace(), "it writes nothing later")
        #expect(setup.recorded == .timeUp)
        Self.comeBack(setup)
        #expect(setup.unlock.hasUnsavedChanges)
        #expect(setup.unlock.saveFailure?.problem == .timeUp)
    }

    @Test("What was heard of another vault does not silence this one")
    func heardOfAnotherVault() async throws {
        let setup = try await Setup()
        _ = try await UnreadFailureTests.familyFailedWorkOpen(setup)
        setup.unlock.saveFailureShown()
        Self.comeBack(setup)
        setup.held.end(.failure(.replace(.noSpace)))
        Self.leave(setup)
        _ = await setup.session.leavingSave?.value
        #expect(setup.unlock.saveFailure?.vault == setup.unlock.title)
    }
}
