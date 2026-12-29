// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit
import Testing
@testable import Kadbix

/// #319: a save refused because the edits make the vault too large. An edit is a way out; without one, Kadbix does not
/// write the whole vault again by itself to hear the same answer. The other failures keep their rules.
@MainActor
@Suite("Too large, then again", .timeLimit(.minutes(2)))
struct TooLargeRetryTests {
    typealias Setup = AutoLockSaveTests.Setup
    static let tooLarge = VaultWriteError.replace(.tooLarge)

    /// A vault whose save was just refused with `error`; `read`: its alert was read.
    static func refused(_ error: VaultWriteError = tooLarge, read: Bool = true) async throws -> Setup {
        let setup = try await Setup()
        setup.held.end(.failure(error))
        #expect(await setup.session.save() == .failed(error))
        if read { setup.unlock.saveFailureShown() }
        return setup
    }

    static func advice(_ unlock: UnlockModel) -> String {
        UnsavedChanges(nextSaveWouldFail: unlock.nextSaveWouldFail, refusedForSize: unlock.refusedForSize).explanation.key
    }

    @Test("Refused, then edited: Save is advised again and the next save is tried; it may land")
    func editAllowsAnotherTry() async throws {
        let setup = try await Self.refused()
        let unlock = setup.unlock
        #expect(unlock.nextSaveWouldFail && unlock.refusedForSize)
        #expect(Self.advice(unlock).contains("make the vault smaller"))
        try SaveStateTests.edit(unlock, "Smaller")
        #expect(!unlock.nextSaveWouldFail && !unlock.refusedForSize)
        #expect(Self.advice(unlock).contains("Tap Save"))
        // An entry's edit does the same.
        setup.held.end(.failure(Self.tooLarge))
        await setup.session.save()
        #expect(unlock.nextSaveWouldFail)
        let root = try #require(unlock.database?.root.uuid)
        var draft = try #require(unlock.newEntryDraft(in: root))
        draft.title.text = "New"
        #expect(try unlock.apply(draft))
        #expect(!unlock.nextSaveWouldFail && !unlock.refusedForSize)
        setup.held.end(.success(SaveStateTests.landed))
        LeavingSaveTests.leave(setup)
        #expect(await setup.session.leavingSave?.value == .saved(setup.url))
        #expect(setup.held.requests.count == 3)
        #expect(!unlock.hasUnsavedChanges)
    }

    @Test("Left again and again with nothing edited: not written again, not said again; the next launch would give the reason",
          arguments: [true, false])
    func leaving(read: Bool) async throws {
        let setup = try await Self.refused(read: read)
        for turn in 1...3 {
            LeavingSaveTests.leave(setup)
            #expect(setup.recorded == .tooLarge, "turn \(turn): at once, iOS may close the app at any moment")
            for _ in 0..<100 { await Task.yield() }
            try #require(setup.held.requests.count == 1, "turn \(turn): the writer was called")
            _ = await setup.session.leavingSave?.value
            #expect(setup.recorded == .tooLarge, "turn \(turn)")
            LeavingSaveTests.comeBack(setup)
            #expect(setup.unlock.unreadFailures.count == (read ? 0 : 1), "turn \(turn)")
            #expect(setup.recorded == (read ? nil : .tooLarge), "turn \(turn)")
            #expect(setup.unlock.hasUnsavedChanges && !setup.unlock.isSaving && setup.session.isOpened)
        }
        #expect(setup.unlock.nextSaveWouldFail && setup.unlock.refusedForSize)
    }

    @Test("The vault locks by itself: not written again, and the loss is said with its reason",
          arguments: AutoLockSaveTests.Trigger.allCases)
    func locking(trigger: AutoLockSaveTests.Trigger) async throws {
        let setup = try await Self.refused()
        setup.autoLock(trigger)
        #expect(setup.unlock.phase == .locked && setup.unlock.database == nil)
        for _ in 0..<100 { await Task.yield() }
        try #require(setup.held.requests.count == 1, "the writer was called")
        _ = await setup.running?.value
        #expect(setup.unlock.saveFailure?.problem == .write(Self.tooLarge))
        #expect(setup.unlock.saveFailure?.lockedMeanwhile == true)
        #expect(setup.unlock.unreadFailures.count == 1)
        #expect(setup.recorded == .tooLarge)
        #expect(!setup.unlock.refusedForSize && setup.unlock.lateSave == nil)
        // Opened again: nothing is left of the refusal.
        await VaultSessionTests.unlockAndWait(setup.session)
        try SaveStateTests.edit(setup.unlock, "Again")
        setup.held.end(.success(SaveStateTests.landed))
        LeavingSaveTests.leave(setup)
        #expect(await setup.session.leavingSave?.value == .saved(setup.url))
    }

    @Test("The Save button always tries")
    func button() async throws {
        let setup = try await Self.refused()
        setup.held.end(.success(SaveStateTests.landed))
        #expect(await setup.session.save() == .saved(setup.url))
        #expect(setup.held.requests.count == 2)
        #expect(!setup.unlock.refusedForSize && !setup.unlock.nextSaveWouldFail)
    }

    @Test("Any other failure keeps its rule: each leaving tries, and an edit does not change what the screen advises", arguments: [
        VaultWriteError.conflict(found: SaveMessageTests.fingerprint), .replace(.noSpace), .backup(.noSpace), .access(.unavailable),
        .replace(.notFound), .currentFileUnreadable(.tooLarge)
    ])
    func others(error: VaultWriteError) async throws {
        let setup = try await Self.refused(error)
        let unlock = setup.unlock
        #expect(!unlock.refusedForSize)
        #expect(unlock.nextSaveWouldFail == !error.canBeRetried)
        for turn in 2...3 {
            setup.held.end(.failure(error))
            LeavingSaveTests.leave(setup)
            _ = await setup.session.leavingSave?.value
            #expect(setup.held.requests.count == turn)
            #expect(setup.recorded == SaveJournal.Ending(.write(error)))
            LeavingSaveTests.comeBack(setup)
        }
        try SaveStateTests.edit(unlock, "More")
        #expect(unlock.nextSaveWouldFail == !error.canBeRetried)
        setup.held.end(.failure(error))
        setup.session.deviceLocked()
        _ = await setup.session.lockSave?.value
        #expect(setup.held.requests.count == 4)
    }
}
