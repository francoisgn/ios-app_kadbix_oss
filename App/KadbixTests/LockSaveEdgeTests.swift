// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit
import Testing
@testable import Kadbix

/// #254, #286: a file left in doubt, a save of the lock that does not end, a row whose identifier changes (review round 1 of
/// #287).
@MainActor
@Suite("Lock save: doubt, stop, row", .timeLimit(.minutes(2)))
struct LockSaveEdgeTests {
    typealias Setup = AutoLockSaveTests.Setup
    nonisolated static let conflict = VaultWriteError.conflict(found: SaveMessageTests.fingerprint)

    // MARK: The doubt about the file

    @Test("A doubt, a try by the user that settles nothing, then the lock: the doubt is recorded and said again",
          arguments: [conflict, .access(.unavailable)])
    func doubtAfterAManualTry(error: VaultWriteError) async throws {
        let setup = try await Setup()
        setup.held.end(.failure(.readBack(.unreadable(.unavailable))))
        await setup.session.save()
        setup.unlock.saveFailureShown()
        setup.held.end(.failure(error))
        await setup.session.save()
        if error == Self.conflict {
            #expect(setup.unlock.saveFailure == nil && setup.session.merges.flow != nil, "the merge screen says it (#41)")
            setup.session.merges.close()
        } else {
            #expect(setup.unlock.saveFailure?.problem == .write(error), "the user hears how this try ended")
            setup.unlock.saveFailureShown()
        }
        setup.session.scenePhaseChanged(.background)
        #expect(setup.recorded == .notConfirmed)
        setup.held.end(.failure(error))
        setup.session.deviceLocked()
        _ = await setup.running?.value
        #expect(setup.unlock.saveFailure.map { SaveJournal.Ending($0.problem) } == .notConfirmed)
        #expect(setup.recorded == .notConfirmed)
    }

    @Test("A doubt that nobody has read yet is not replaced by the next failure of the same changes")
    func unreadDoubt() async throws {
        let setup = try await Setup()
        setup.held.end(.failure(.readBack(.unreadable(.unavailable))))
        await setup.session.save()
        setup.held.end(.failure(Self.conflict))
        await setup.session.save()
        #expect(setup.unlock.saveFailure.map { SaveJournal.Ending($0.problem) } == .notConfirmed)
        #expect(setup.unlock.unreadFailures.count == 1)
    }

    @Test("A doubt settled by a read-back that found the previous version is over")
    func doubtSettledByReading() async throws {
        let setup = try await Setup()
        setup.held.end(.failure(.readBack(.unreadable(.unavailable))))
        await setup.session.save()
        setup.unlock.saveFailureShown()
        setup.held.end(.failure(.readBack(.mismatch(previousIntact: true))))
        await setup.session.save()
        setup.unlock.saveFailureShown()
        setup.session.scenePhaseChanged(.background)
        #expect(setup.recorded == .underway, "a save as any other")
    }

    // MARK: A save of the lock that does not end

    @Test("The lock's save does not end: Stop on the unlock screen ends the wait, the vault opens, and that save writes nothing")
    func stoppedFromTheUnlockScreen() async throws {
        let flow = try await SaveFlowTests.Flow()
        let original = try Data(contentsOf: flow.url)
        try flow.edit("Mine")
        let other = try await OtherWriter(holding: flow.url)
        flow.session.deviceLocked()
        let save = try #require(flow.session.lockSave)
        flow.unlock.password = try DatabaseOpenerTests.password()
        flow.unlock.unlock()
        #expect(flow.unlock.phase == .opening && flow.unlock.lateSave == .saving)
        #expect(flow.unlock.canStopSaving)
        flow.unlock.stopSaving()
        #expect(await save.value == .stopped)
        #expect(flow.unlock.lateSave == nil && flow.unlock.saveFailure == nil, "the user asked for it")
        #expect(await other.finish())
        await flow.unlock.openTask?.value
        flow.session.unlockChanged()
        #expect(flow.unlock.database != nil)
        #expect(try Data(contentsOf: flow.url) == original)
        // The next save waits for whatever is left of the stopped one, and is no conflict.
        try flow.edit("Again")
        guard case .saved = await flow.session.save() else {
            Issue.record("not saved: \(String(describing: flow.unlock.saveFailure))")
            return
        }
        #expect(try await flow.stored(at: flow.url) == "Again")
    }

    @Test("Once it replaces the file, the lock's save cannot be stopped, and the unlock waits for its end")
    func notStoppedDuringTheReplace() async throws {
        let setup = try await Setup()
        setup.session.deviceLocked()
        await setup.held.started()
        #expect(setup.unlock.canStopSaving)
        #expect(try #require(setup.held.controls.first).beginReplace())
        await StorageTests.until("the replace is known") { !setup.unlock.canStopSaving }
        #expect(!setup.unlock.canStopSaving)
        setup.unlock.stopSaving()
        setup.unlock.unlock()
        for _ in 0..<200 { await Task.yield() }
        #expect(setup.unlock.phase == .opening)
        setup.held.end(.success(SaveStateTests.landed))
        #expect(await setup.session.lockSave?.value == .saved(setup.url))
        await setup.unlock.openTask?.value
        #expect(setup.session.isOpened)
    }

    @Test("Stop ends the save of the vault on screen, not another vault's")
    func stopsOnlyItsOwn() async throws {
        let setup = try await Setup()
        setup.session.deviceLocked()
        let save = try #require(setup.session.lockSave)
        await setup.held.started()
        setup.session.picked(try setup.sandbox.file("Work.kdbx"))
        #expect(!setup.unlock.canStopSaving)
        setup.unlock.stopSaving()
        #expect(try !#require(setup.held.controls.first).isStopped)
        setup.held.end(.success(SaveStateTests.landed))
        #expect(await save.value == .saved(setup.url))
    }

    // MARK: One row for the save and its record

    /// The list cannot be read at launch: the vault gets a row of its own, until the saved list gives it back its older one.
    @MainActor
    struct Merging {
        let setup: AutoLockSaveTests.Setup
        let session: VaultSession
        let saved: VaultRecord.ID
        let temporary: VaultRecord.ID
        var path: String { setup.sandbox.store.file.path(percentEncoded: false) }

        init() async throws {
            setup = try await Setup()
            saved = try #require(setup.session.row)
            setup.unlock.lock()
            let path = setup.sandbox.store.file.path(percentEncoded: false)
            try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: path)
            let (held, database) = (setup.held, try UnlockModelTests.database())
            session = VaultSession(
                vaults: VaultsModelTests.patient(setup.sandbox.store),
                unlock: UnlockModel(
                    open: { _, _ in .success(.inMemory(database)) }, save: { await held.run($0, $1) },
                    backups: setup.sandbox.folder.appending(path: "Backups"), keepRunning: { _ in {} }),
                journal: SaveJournal(folder: setup.journalFolder))
            session.announce = { _ in }
            session.picked(setup.url)
            await VaultSessionTests.unlockAndWait(session)
            temporary = try #require(session.row)
            try SaveStateTests.edit(session.unlock, "Edited")
        }

        /// The saved list reads again: the next change of the list merges the two.
        func merge() throws {
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: path)
            session.vaults.setSort(.name)
            #expect(session.vaults.library.records.map(\.id) == [saved])
            #expect(saved != temporary)
        }
    }

    @Test("The row got its older identifier back: what is recorded when the app leaves is found at the next launch")
    func leavingAfterAMerge() async throws {
        let merging = try await Merging()
        try merging.merge()
        merging.session.scenePhaseChanged(.background)
        #expect(SaveLaunchTests.relaunch(merging.setup).unlock.saveFailure?.problem == .interrupted)
    }

    @Test("The row gets its older identifier back during a save: the record follows, up to its end, and goes once it was read")
    func mergeDuringASave() async throws {
        let merging = try await Merging()
        let session = merging.session
        session.deviceLocked()
        await merging.setup.held.started()
        try merging.merge()
        #expect(SaveLaunchTests.relaunch(merging.setup).unlock.saveFailure?.problem == .interrupted)
        merging.setup.held.end(.failure(.replace(.noSpace)))
        _ = await session.lockSave?.value
        #expect(SaveLaunchTests.relaunch(merging.setup).unlock.saveFailure?.problem == .write(.replace(.noSpace)))
        session.unlock.saveFailureShown()
        #expect(SaveLaunchTests.relaunch(merging.setup).unlock.saveFailure == nil)
    }

    @Test("The list reads again when a vault opens: what an earlier launch left is said then, before a save takes its record")
    func toldWhenAVaultOpens() async throws {
        let merging = try await Merging()
        SaveJournal(folder: merging.setup.journalFolder).write(.timeUp, for: merging.saved)
        merging.session.scenePhaseChanged(.active)
        #expect(merging.session.unlock.saveFailure == nil, "the list is not known")
        merging.session.unlock.lock()
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: merging.path)
        await VaultSessionTests.unlockAndWait(merging.session)
        #expect(merging.session.unlock.saveFailure?.problem == .timeUp)
    }

    @Test("A vault that got its row during a save: what is recorded later is under that row too")
    func rowFromASave() async throws {
        let setup = try await Setup()
        setup.session.vaults.remove(try #require(setup.session.row))
        setup.held.end(.success(SaveStateTests.landed))
        await setup.session.save()
        let row = try #require(setup.session.vaults.library.records.first?.id)
        #expect(row != setup.session.row)
        // An entry being typed and nothing to save: only the record of leaving, under the row that the model is told of.
        let editor = GroupEditorModel(group: try #require(setup.unlock.database?.root), unlock: setup.unlock)
        editor.name = "Typed"
        setup.session.scenePhaseChanged(.background)
        #expect(setup.unlock.journal?.ending(of: row) == .unsaved)
        withExtendedLifetime(editor) {}
    }

    @Test("The older identifier has a record of its own, not said yet: both are said")
    func mergeOverARecord() async throws {
        let merging = try await Merging()
        SaveJournal(folder: merging.setup.journalFolder).write(.timeUp, for: merging.saved)
        merging.setup.held.end(.failure(.replace(.noSpace)))
        merging.session.deviceLocked()
        _ = await merging.session.lockSave?.value
        try merging.merge()
        merging.session.scenePhaseChanged(.active)
        var said: [UnlockModel.SaveProblem] = []
        while let unread = merging.session.unlock.unread, said.count < 5 {
            said.append(unread.failure.problem)
            merging.session.unlock.saveFailureRead(unread.id)
        }
        #expect(said == [.write(.replace(.noSpace)), .timeUp])
        #expect(SaveLaunchTests.relaunch(merging.setup).unlock.saveFailure == nil)
    }
}
