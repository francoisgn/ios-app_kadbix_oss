// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit
import Testing
@testable import Kadbix

/// #254, docs/DECISIONS.md `security.autolock_unsaved`: a vault that locks by itself with unsaved changes saves them, and
/// is locked before that save ends. The write is played (`SaveStateTests.HeldSave`), except where a real file decides.
@MainActor
@Suite("Auto-lock saves", .timeLimit(.minutes(2)))
struct AutoLockSaveTests {
    static let clock = ContinuousClock.now

    /// A vault of My Vaults, open, with one edit.
    @MainActor
    struct Setup {
        let sandbox: VaultsModelTests.Sandbox
        let held = SaveStateTests.HeldSave()
        let session: VaultSession
        let url: URL
        var unlock: UnlockModel { session.unlock }
        var journalFolder: URL { sandbox.folder.appending(path: "Saves") }
        /// What the next launch would find about the vault on screen.
        var recorded: SaveJournal.Ending? { SaveJournal(folder: journalFolder).leftovers().first?.ending }

        init(keepRunning: @escaping UnlockModel.KeepRunning = { _ in {} }) async throws {
            sandbox = try VaultsModelTests.Sandbox()
            url = try sandbox.file("Family.kdbx")
            let (held, database) = (held, try UnlockModelTests.database())
            session = VaultSession(
                vaults: VaultsModelTests.patient(sandbox.store),
                unlock: UnlockModel(
                    open: { _, _ in .success(.inMemory(database)) }, save: { await held.run($0, $1) },
                    backups: sandbox.folder.appending(path: "Backups"), keepRunning: keepRunning),
                journal: SaveJournal(folder: sandbox.folder.appending(path: "Saves")))
            session.announce = { _ in }
            session.picked(url)
            await VaultSessionTests.unlockAndWait(session)
            try SaveStateTests.edit(session.unlock, "Edited")
        }

        /// The save that the lock started, or the one that leaving the app had started.
        var running: Task<UnlockModel.SaveOutcome, Never>? { session.lockSave ?? session.leavingSave }

        func comeBack(after delay: Duration) {
            session.scenePhaseChanged(.background, at: AutoLockSaveTests.clock)
            session.scenePhaseChanged(.active, at: AutoLockSaveTests.clock.advanced(by: delay))
        }

        /// The vault locks by itself, one way or the other.
        func autoLock(_ trigger: Trigger = .deviceLock) {
            switch trigger {
            case .deviceLock: session.deviceLocked()
            case .delay: comeBack(after: AutoLock.passwordDelay)
            }
        }
    }

    enum Trigger: CaseIterable { case deviceLock, delay }

    @Test("Locked by itself with unsaved changes: locked at once, before the save ends; the save has the edits, and lands",
          arguments: Trigger.allCases)
    func savesAndLocks(trigger: Trigger) async throws {
        let setup = try await Setup()
        let (unlock, row) = (setup.unlock, try #require(setup.session.row))
        setup.autoLock(trigger)
        // In the same turn: nothing waits for the save.
        #expect(unlock.phase == .locked)
        #expect(unlock.database == nil && unlock.saving == nil && !unlock.hasUnsavedChanges && !unlock.isSaving)
        let save = try #require(setup.running)
        #expect(unlock.lateSave == .saving)
        await setup.held.started()
        let request = try #require(setup.held.requests.first)
        #expect(request.database.root.name == "Edited")
        #expect(request.vault == row)
        #expect(request.url == setup.url)
        setup.held.end(.success(SaveStateTests.landed))
        #expect(await save.value == .saved(setup.url))
        #expect(unlock.lateSave == .saved)
        #expect(unlock.saveFailure == nil)
        #expect(unlock.phase == .locked)
    }

    @Test("Back within the delay: not locked. Nothing unsaved: locked without a save")
    func nothingToDo() async throws {
        let setup = try await Setup()
        setup.held.end(.success(SaveStateTests.landed))
        setup.comeBack(after: .seconds(5))
        #expect(setup.session.isOpened && setup.session.lockSave == nil)
        _ = await setup.session.leavingSave?.value
        #expect(setup.session.isOpened)
        setup.unlock.lock()
        await VaultSessionTests.unlockAndWait(setup.session)
        setup.session.deviceLocked()
        #expect(setup.unlock.phase == .locked)
        #expect(setup.session.lockSave == nil)
        #expect(setup.unlock.lateSave == nil)
        #expect(setup.held.requests.count == 1, "the one of leaving the app")
    }

    @Test("Lock, chosen by the user, does not save: it asked, and the user said to discard")
    func manualLock() async throws {
        let setup = try await Setup()
        setup.unlock.lock()
        for _ in 0..<100 { await Task.yield() }
        #expect(setup.held.requests.isEmpty)
        #expect(setup.session.lockSave == nil)
    }

    @Test("The save's own background time starts before the device-lock notification returns: the caller ends its own then")
    func backgroundTimeWithoutAGap() async throws {
        var began = 0
        let setup = try await Setup(keepRunning: { _ in began += 1; return {} })
        setup.session.deviceLocked()
        #expect(began == 1)
        setup.held.end(.success(SaveStateTests.landed))
        _ = await setup.session.lockSave?.value
    }

    @Test("VoiceOver hears that the changes were saved when the user is back, and only then", arguments: [true, false])
    func announced(isBack: Bool) async throws {
        let setup = try await Setup()
        let log = EventLog()
        setup.session.announce = { log.add($0) }
        if isBack {
            setup.autoLock(.delay)
        } else {
            setup.session.scenePhaseChanged(.background)
            setup.session.deviceLocked()
        }
        #expect(log.events.isEmpty)
        setup.held.end(.success(SaveStateTests.landed))
        _ = await setup.running?.value
        if isBack { #expect(await log.wait(for: String(localized: "Your changes were saved."))) }
        for _ in 0..<100 { await Task.yield() }
        #expect(log.events == (isBack ? [String(localized: "Your changes were saved.")] : []))
    }

    @Test("The save fails: the vault stays locked, and it is said by its file's name, with the reason and the edits gone",
          arguments: [VaultWriteError.replace(.noSpace), .conflict(found: SaveMessageTests.fingerprint), .access(.unavailable)])
    func failure(error: VaultWriteError) async throws {
        let setup = try await Setup()
        #expect(setup.unlock.title != "Family", "the database has a name of its own")
        setup.held.end(.failure(error))
        setup.autoLock()
        #expect(await setup.session.lockSave?.value == .failed(error))
        #expect(setup.unlock.phase == .locked && setup.unlock.database == nil)
        let failure = try #require(setup.unlock.saveFailure)
        #expect(failure.problem == .write(error))
        #expect(failure.vault == "Family")
        #expect(failure.lockedMeanwhile)
        #expect(setup.unlock.lateSave == nil)
    }

    @Test("After a save that failed: tried again, whatever the failure was; the last word is what the new save did")
    func afterAFailure() async throws {
        let setup = try await Setup()
        setup.held.end(.failure(.conflict(found: SaveMessageTests.fingerprint)))
        await setup.session.save()
        #expect(setup.unlock.nextSaveWouldFail && setup.unlock.saveFailure != nil)
        setup.held.end(.success(SaveStateTests.landed))
        setup.autoLock()
        #expect(await setup.session.lockSave?.value == .saved(setup.url))
        #expect(setup.unlock.saveFailure == nil)
        #expect(setup.unlock.lateSave == .saved)
    }

    @Test("Locked during the user's own save: that one goes on, no second one starts")
    func duringASave() async throws {
        let setup = try await Setup()
        let save = Task { await setup.session.save() }
        await setup.held.started()
        setup.autoLock()
        #expect(setup.unlock.phase == .locked)
        #expect(setup.session.lockSave == nil)
        setup.held.end(.success(SaveStateTests.landed))
        #expect(await save.value == .saved(setup.url))
        #expect(setup.held.requests.count == 1)
        #expect(setup.unlock.lateSave == .saved)
    }

    @Test("Locked just after the user's Stop, or after iOS stopped it: a new save takes the edits, and only its end is said",
          arguments: [SaveControl.StopReason.user, .timeUp])
    func afterAStop(reason: SaveControl.StopReason) async throws {
        let setup = try await Setup()
        let stopped = Task { await setup.session.save() }
        await setup.held.started()
        // The stopped save has not told the model yet: same turn.
        try #require(setup.held.controls.first).stop(reason)
        setup.autoLock()
        let save = try #require(setup.session.lockSave)
        _ = await stopped.value
        #expect(setup.unlock.saveFailure == nil)
        #expect(setup.unlock.lateSave == .saving)
        await setup.held.started(2)
        #expect(try #require(setup.held.requests.dropFirst().first).database.root.name == "Edited")
        // The first one still waits in the played provider: two ends.
        setup.held.end(.success(SaveStateTests.landed))
        setup.held.end(.success(SaveStateTests.landed))
        #expect(await save.value == .saved(setup.url))
        #expect(setup.unlock.lateSave == .saved)
        #expect(setup.unlock.saveFailure == nil)
    }

    @Test("A vault without a row gets one after the lock, for its backup; when that fails the save is refused, and said",
          arguments: [true, false])
    func withoutARow(canBeListed: Bool) async throws {
        let setup = try await Setup()
        setup.session.vaults.remove(try #require(setup.session.row))
        if !canBeListed { try FileManager.default.removeItem(at: setup.url) }
        setup.held.end(.success(SaveStateTests.landed))
        setup.autoLock()
        #expect(setup.unlock.phase == .locked)
        #expect(setup.session.vaults.library.records.isEmpty, "the lock does not wait for the list")
        let outcome = try #require(await setup.session.lockSave?.value)
        if canBeListed {
            #expect(outcome == .saved(setup.url))
            #expect(setup.held.requests.map(\.vault) == setup.session.vaults.library.records.map(\.id))
            #expect(setup.recorded == .saved, "recorded as soon as it has a row")
        } else {
            #expect(outcome == .failed(.backup(.failed("not in My Vaults"))))
            #expect(setup.held.requests.isEmpty)
            #expect(setup.unlock.saveFailure?.vault == "Family")
        }
    }

    // MARK: Real files

    @Test("A real file: locked by itself, then unlocked again: the edit is there, its previous version in the backups")
    func realFile() async throws {
        let flow = try await SaveFlowTests.Flow()
        let original = try Data(contentsOf: flow.url)
        try flow.edit("Saved by the lock")
        flow.session.deviceLocked()
        #expect(flow.unlock.database == nil)
        // No wait here: the unlock waits for the save.
        try await flow.reopen()
        #expect(flow.unlock.database?.root.name == "Saved by the lock")
        let store = try VaultBackupFolder.store(for: try #require(flow.session.row), in: flow.backups)
        #expect(try store.list().map { try store.contents(of: $0) } == [original])
        // The row followed the new file, and the next save is no false conflict.
        try flow.edit("Again")
        guard case .saved = await flow.session.save() else {
            Issue.record("not saved: \(String(describing: flow.unlock.saveFailure))")
            return
        }
    }

    @Test("A real file changed elsewhere: locked by itself, nothing overwritten, and said")
    func realConflict() async throws {
        let flow = try await SaveFlowTests.Flow()
        try flow.edit("Mine")
        let theirs = Data("saved by another device".utf8)
        try theirs.write(to: flow.url, options: .atomic)
        flow.session.deviceLocked()
        _ = await flow.session.lockSave?.value
        #expect(try Data(contentsOf: flow.url) == theirs)
        guard case .write(.conflict)? = flow.unlock.saveFailure?.problem else {
            Issue.record("the conflict is not said")
            return
        }
        #expect(flow.unlock.saveFailure?.lockedMeanwhile == true)
    }

    @Test("A KDBX 3.1 vault: locked by itself, the file untouched, and the reason is the format")
    func kdbx31() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let url = sandbox.folder.appending(path: "Old.kdbx")
        let original = try DatabaseOpenerTests.fixture("keepassxc-2.7.6/password.kdbx")
        try original.write(to: url)
        let unlock = UnlockModel(backups: sandbox.folder.appending(path: "Backups"))
        let session = VaultSession(vaults: VaultsModelTests.patient(sandbox.store), unlock: unlock)
        session.picked(url)
        unlock.password = try DatabaseOpenerTests.password()
        await VaultSessionTests.unlockAndWait(session)
        try SaveStateTests.edit(unlock, "Edited")
        session.deviceLocked()
        #expect(unlock.database == nil)
        #expect(await session.lockSave?.value == .failed(.serialization(.kdbx3RequiresUpgrade)))
        #expect(unlock.saveFailure == .init(
            problem: .write(.serialization(.kdbx3RequiresUpgrade)), vault: "Old", row: session.row, lockedMeanwhile: true))
        #expect(try Data(contentsOf: url) == original)
    }
}
