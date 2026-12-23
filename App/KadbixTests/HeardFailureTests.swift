// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit
import Testing
@testable import Kadbix

/// #254, `storage.save_on_leaving`: a failure that was read is not said again at each return, and that silence never reaches
/// another vault, nor changes that are lost (review round 2 of #287).
@MainActor
@Suite("Failures already read", .timeLimit(.minutes(2)))
struct HeardFailureTests {
    typealias Setup = AutoLockSaveTests.Setup

    static func openWork(_ setup: Setup) async throws {
        setup.session.picked(try setup.sandbox.file("Work.kdbx"))
        await VaultSessionTests.unlockAndWait(setup.session)
        try SaveStateTests.edit(setup.unlock, "Work edited")
    }

    @Test("Read about a vault that has locked since: the same failure of the next vault is said")
    func nextVault() async throws {
        let setup = try await Setup()
        setup.held.end(.failure(.access(.unavailable)))
        await setup.session.save()
        setup.unlock.saveFailureShown()
        setup.unlock.lock()
        try await Self.openWork(setup)
        setup.held.end(.failure(.access(.unavailable)))
        LeavingSaveTests.leave(setup)
        _ = await setup.session.leavingSave?.value
        #expect(setup.unlock.saveFailure?.problem == .write(.access(.unavailable)))
    }

    @Test("A save on leaving outlives its vault's lock and fails as the open vault did: said, those changes are lost")
    func lockedVault() async throws {
        let setup = try await Setup()
        let family = try #require(setup.session.row)
        LeavingSaveTests.leave(setup)
        let save = try #require(setup.session.leavingSave)
        await setup.held.started()
        setup.session.deviceLocked()
        LeavingSaveTests.comeBack(setup)
        try await Self.openWork(setup)
        // Refused at once, without the played provider that the first save still waits for.
        let refused = Task { await setup.session.save() }
        await setup.held.started(2)
        try #require(setup.held.controls.dropFirst().first).stop(.timeUp)
        #expect(await refused.value == .timeUp)
        setup.unlock.saveFailureShown()
        setup.held.controls[0].stop(.timeUp)
        #expect(await save.value == .timeUp)
        #expect(setup.unlock.saveFailure?.row == family)
        #expect(setup.unlock.saveFailure?.lockedMeanwhile == true)
    }

    @Test("Another failure still unread, then the one that was read comes back: one alert, with the last reason, recorded until read")
    func unreadThenHeard() async throws {
        let setup = try await Setup()
        setup.held.end(.failure(.access(.unavailable)))
        await setup.session.save()
        setup.unlock.saveFailureShown()
        for error in [VaultWriteError.replace(.noSpace), .access(.unavailable)] {
            setup.held.end(.failure(error))
            LeavingSaveTests.leave(setup)
            _ = await setup.session.leavingSave?.value
            LeavingSaveTests.comeBack(setup)
            #expect(setup.unlock.saveFailure?.problem == .write(error))
            #expect(setup.unlock.unreadFailures.count == 1)
            #expect(setup.recorded == SaveJournal.Ending(.write(error)), "not read yet")
        }
    }
}
