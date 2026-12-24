// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit
import Testing
@testable import Kadbix

/// LOT-041 part 3: a save whose vault locks, or whose app goes to the background, before it ends. The write is played
/// (`SaveStateTests.HeldSave`).
@MainActor
@Suite("Save and lock", .timeLimit(.minutes(2)))
struct SaveLockTests {
    /// What a locked vault is called: its file's name. The database's own name is part of what is encrypted.
    static let fileName = SaveStateTests.file.deletingPathExtension().lastPathComponent

    @Test("Locked during a save: the vault locks at once, the save goes on to its end and changes nothing on screen")
    func lockedDuringSave() async throws {
        let held = SaveStateTests.HeldSave()
        let model = try await SaveStateTests.opened(held)
        let save = Task { await model.save(for: SaveStateTests.row) }
        await held.started()
        model.lock()
        #expect(model.phase == .locked)
        #expect(model.database == nil && model.saving == nil)
        #expect(!model.isSaving)
        #expect(model.canStopSaving, "from the unlock screen (review of #287)")
        held.end(.success(SaveStateTests.landed))
        #expect(await save.value == .saved(SaveStateTests.file))
        #expect(model.phase == .locked)
        #expect(model.saving == nil && model.saveFailure == nil)
    }

    @Test("Locked during a save that then fails: said, with the edits lost")
    func lockedDuringFailedSave() async throws {
        let held = SaveStateTests.HeldSave()
        let model = try await SaveStateTests.opened(held)
        #expect(model.title != Self.fileName, "the database has a name of its own")
        let save = Task { await model.save(for: SaveStateTests.row) }
        await held.started()
        model.lock()
        held.end(.failure(.replace(.noSpace)))
        #expect(await save.value == .failed(.replace(.noSpace)))
        #expect(model.saveFailure == .init(
            problem: .write(.replace(.noSpace)), vault: Self.fileName, row: SaveStateTests.row, lockedMeanwhile: true))
        #expect(!model.hasUnsavedChanges)
    }

    @Test("A failure said about a vault keeps that vault's name when another one, opened since, locks")
    func failureKeepsItsVault() async throws {
        let held = SaveStateTests.HeldSave()
        let model = try await SaveStateTests.opened(held)
        let save = Task { await model.save(for: SaveStateTests.row) }
        await held.started()
        model.choose(URL(filePath: "/tmp/kadbix-save-lock-other.kdbx"))
        model.unlock()
        await model.openTask?.value
        held.end(.failure(.replace(.noSpace)))
        _ = await save.value
        model.lock()
        #expect(model.saveFailure == .init(
            problem: .write(.replace(.noSpace)), vault: Self.fileName, row: SaveStateTests.row, lockedMeanwhile: true))
    }

    @Test("Unlocked again while its save still runs: the open waits for it, so it reads what was saved; Lock ends the wait")
    func reopenedDuringSave() async throws {
        let held = SaveStateTests.HeldSave()
        let model = try await SaveStateTests.opened(held)
        let save = Task { await model.save(for: SaveStateTests.row) }
        await held.started()
        model.lock()
        model.unlock()
        let stopped = model.openTask
        model.lock()
        await stopped?.value
        #expect(model.opens == 1)
        model.unlock()
        for _ in 0..<100 { await Task.yield() }
        #expect(model.phase == .opening)
        held.end(.success(SaveStateTests.landed))
        _ = await save.value
        await model.openTask?.value
        #expect(model.opens == 2)
        // The save of the first open says nothing about the second.
        #expect(model.saving?.fingerprint != SaveStateTests.landed)
    }

    /// What happens to the app while a save waits in the background.
    enum Moment: CaseIterable { case expiryThenLock, lockThenExpiry, expiryOnly }

    @Test("The background time ends before the replace: the save stops, and that is said with what became of the edits",
          arguments: Moment.allCases)
    func timeIsUp(moment: Moment) async throws {
        let held = SaveStateTests.HeldSave()
        var expire: (@MainActor @Sendable () -> Void)?
        let model = try await SaveStateTests.opened(held, keepRunning: { expire = $0; return {} })
        let title = model.title
        #expect(title != Self.fileName, "the database has a name of its own")
        let save = Task { await model.save(for: SaveStateTests.row) }
        await held.started()
        let timeIsUp = try #require(expire)
        if moment == .lockThenExpiry { model.lock() }
        timeIsUp()
        if moment == .expiryThenLock { model.lock() }
        #expect(await save.value == .timeUp)
        #expect(model.saveFailure == .init(
            problem: .timeUp, vault: moment == .expiryOnly ? title : Self.fileName, row: SaveStateTests.row,
            lockedMeanwhile: moment != .expiryOnly))
        #expect(model.hasUnsavedChanges == (moment == .expiryOnly))
        #expect(model.lateSave == nil)
    }

    @Test("The time ends after the user's Stop: the user knows, no alert; or after the replace started: the save goes on")
    func timeIsUpTooLate() async throws {
        let held = SaveStateTests.HeldSave()
        var expire: (@MainActor @Sendable () -> Void)?
        let model = try await SaveStateTests.opened(held, keepRunning: { expire = $0; return {} })
        let stopped = Task { await model.save(for: SaveStateTests.row) }
        await held.started()
        model.stopSaving()
        expire?()
        #expect(await stopped.value == .stopped)
        #expect(model.saveFailure == nil)
        held.end(.failure(.access(.failed("stopped"))))
        let replaced = Task { await model.save(for: SaveStateTests.row) }
        await held.started(2)
        #expect(try #require(held.controls.dropFirst().first).beginReplace())
        expire?()
        held.end(.success(SaveStateTests.landed))
        #expect(await replaced.value == .saved(SaveStateTests.file))
        #expect(model.saveFailure == nil)
    }

    @Test("Locked during a save: the unlock screen says that it goes on, then that it landed; a new open says nothing")
    func lateSave() async throws {
        let held = SaveStateTests.HeldSave()
        let model = try await SaveStateTests.opened(held)
        let save = Task { await model.save(for: SaveStateTests.row) }
        await held.started()
        #expect(model.lateSave == nil)
        model.lock()
        #expect(model.lateSave == .saving)
        model.lock()
        #expect(model.lateSave == .saving, "locked twice")
        model.choose(URL(filePath: "/tmp/kadbix-save-state-other.kdbx"))
        #expect(model.lateSave == nil, "another vault")
        model.choose(SaveStateTests.file)
        #expect(model.lateSave == .saving)
        held.end(.success(SaveStateTests.landed))
        _ = await save.value
        #expect(model.lateSave == .saved)
        model.unlock()
        await model.openTask?.value
        #expect(model.lateSave == nil)
        model.lock()
        #expect(model.lateSave == nil, "nothing was being saved")
    }

    @Test("A failure still on screen when the vault locks says that the edits are gone")
    func lockedAfterFailure() async throws {
        let held = SaveStateTests.HeldSave()
        let model = try await SaveStateTests.opened(held)
        held.end(.failure(.replace(.noSpace)))
        _ = await model.save(for: SaveStateTests.row)
        #expect(model.saveFailure?.lockedMeanwhile == false)
        model.lock()
        #expect(model.saveFailure?.lockedMeanwhile == true)
    }

    @Test("Moved, then locked while its new place is looked up: an unlock there waits for the save, before and after it is known",
          arguments: [false, true])
    func reopenedWhileLookingForTheFile(known: Bool) async throws {
        let held = SaveStateTests.HeldSave()
        let model = try await SaveStateTests.opened(held)
        let moved = URL(filePath: "/tmp/kadbix-save-state-moved.kdbx")
        let place = AsyncStream<URL>.makeStream()
        let asked = TestEvent()
        model.locate = {
            asked.signal()
            for await url in place.stream { return url }
            return nil
        }
        // The place alone once it is known; before that, the row.
        model.rowOnScreen = { known ? nil : SaveStateTests.row }
        let save = Task { await model.save(for: SaveStateTests.row) }
        #expect(await asked.wait(), "the save never looked for its file")
        model.lock()
        if known {
            place.continuation.yield(moved)
            await held.started()
        }
        model.choose(moved)
        model.unlock()
        for _ in 0..<200 { await Task.yield() }
        #expect(model.phase == .opening)
        #expect(model.opens == 1, "the open did not wait")
        if !known { place.continuation.yield(moved) }
        await held.started()
        held.end(.success(SaveStateTests.landed))
        #expect(await save.value == .saved(moved))
        await model.openTask?.value
        #expect(model.opens == 2)
    }

    @Test("In the background the save has its own task; it ends with the save, stopped by the end of the time or not")
    func background() async throws {
        let held = SaveStateTests.HeldSave()
        var expire: (@MainActor @Sendable () -> Void)?
        var ended = 0
        let model = try await SaveStateTests.opened(held, keepRunning: { expire = $0; return { ended += 1 } })
        let save = Task { await model.save(for: SaveStateTests.row) }
        await held.started()
        #expect(ended == 0)
        let timeIsUp = try #require(expire)
        timeIsUp()
        #expect(await save.value == .timeUp)
        #expect(ended == 1)
        #expect(model.hasUnsavedChanges)
    }
}
