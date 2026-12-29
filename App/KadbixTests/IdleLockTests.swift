// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit
import Testing
@testable import Kadbix

/// #331, docs/DECISIONS.md `security.idle_lock`: 5 minutes without a touch or a key in the app, and the vault locks. The
/// clock is injected: no test waits.
@MainActor
@Suite("Idle lock", .timeLimit(.minutes(1)))
struct IdleLockTests {
    nonisolated static let start = ContinuousClock.now

    static func at(_ seconds: Int) -> ContinuousClock.Instant { start.advanced(by: .seconds(seconds)) }

    /// How often the vault was asked to lock.
    @MainActor
    final class Locks {
        var total = 0
        func idle() -> IdleLock { IdleLock(now: IdleLockTests.start) { self.total += 1 } }
    }

    // MARK: The clock

    @Test("The owner's delay: 5 minutes")
    func delay() {
        #expect(IdleLock.delay == .seconds(300))
    }

    @Test("Left alone, it locks at 5 minutes; a touch at 4:59 starts the 5 minutes again")
    func activityRestarts() async {
        let locks = Locks()
        let idle = locks.idle()
        let clock = PlayedClock([{ idle.activity(at: Self.at(299)) }, { #expect(locks.total == 0, "5:00 is 1 s after the touch") }])
        await idle.run(clock: clock)
        #expect(clock.waits == [Self.at(300), Self.at(599), Self.at(899)])
        #expect(locks.total == 1, "9:59, once")
    }

    @Test("A touch that comes after the 5 minutes, before the clock was heard (a stalled app), locks: it does not give 5 more")
    func lateTouch() {
        let locks = Locks()
        let idle = locks.idle()
        idle.activity(at: Self.at(299))
        #expect(locks.total == 0)
        idle.activity(at: Self.at(599))
        #expect(locks.total == 1)
        idle.activity(at: Self.at(600))
        #expect(locks.total == 1, "and the next one starts again")
    }

    @Test("A vault that just opened has its 5 minutes, however long it took to open")
    func restart() async {
        let locks = Locks()
        let idle = locks.idle()
        idle.restart(at: Self.at(1_000))
        #expect(locks.total == 0)
        idle.activity(at: Self.at(1_299))
        #expect(locks.total == 0)
    }

    // MARK: What locks

    typealias Setup = AutoLockSaveTests.Setup

    @Test("Unsaved changes: locked at once, and saved, as by every lock that is not the user's")
    func savesAndLocks() async throws {
        let setup = try await Setup()
        setup.session.lockWhenIdle()
        #expect(setup.unlock.phase == .locked)
        #expect(setup.unlock.database == nil)
        let save = try #require(setup.session.lockSave)
        setup.held.end(.success(SaveStateTests.landed))
        guard case .saved = await save.value else {
            Issue.record("not saved")
            return
        }
        #expect(setup.held.requests.count == 1)
    }

    @Test("A save under way: locked all the same, and that save goes on")
    func duringASave() async throws {
        let setup = try await Setup()
        let save = Task { await setup.session.save() }
        await setup.held.started()
        setup.session.lockWhenIdle()
        #expect(setup.unlock.phase == .locked)
        #expect(setup.unlock.lateSave == .saving)
        setup.held.end(.success(SaveStateTests.landed))
        guard case .saved = await save.value else {
            Issue.record("the save did not go on")
            return
        }
        #expect(setup.held.requests.count == 1, "one save, not two")
    }

    @Test("An editor whose Done was not tapped: closed, and the unlock screen says that it was not kept")
    func draft() async throws {
        let setup = try await Setup()
        setup.session.newEntry(in: try #require(setup.unlock.database?.root.uuid))
        guard case .newEntry(let editor)? = setup.session.editor else {
            Issue.record("no editor")
            return
        }
        editor.draft.title.text = "Typed"
        setup.session.lockWhenIdle()
        #expect(setup.session.editor == nil)
        #expect(setup.unlock.draftLost)
        setup.held.end(.success(SaveStateTests.landed))
        _ = await setup.session.lockSave?.value
    }

    @Test("From an entry, or from My Vaults with the vault left open: nothing of it stays")
    func everyScreen() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let session = try VaultSessionTests.session(sandbox)
        session.picked(try sandbox.file("A.kdbx"))
        await VaultSessionTests.unlockAndWait(session)
        session.path = [.vault, .entry(UUID())]
        session.search.query = "a"
        #expect(!session.search.query.isEmpty)
        session.lockWhenIdle()
        #expect(session.unlock.phase == .locked)
        #expect(session.search.query.isEmpty)
        #expect(session.path == [.vault])
        await VaultSessionTests.unlockAndWait(session)
        session.path = []
        #expect(session.unlockedRow != nil, "left open behind My Vaults")
        session.lockWhenIdle()
        #expect(session.unlockedRow == nil)
        #expect(session.path.isEmpty, "My Vaults stays on screen")
    }

    @Test("The question of the Lock button, and the biometric offer, do not hold the lock back")
    func questionsWaiting() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let session = try BiometricUnlockTests.session(sandbox, store: BiometricUnlockTests.FakeStore())
        session.picked(try sandbox.file("A.kdbx"))
        await BiometricUnlockTests.unlock(session, with: "right")
        #expect(session.biometricOffer != nil)
        session.lockWhenIdle()
        #expect(session.unlock.phase == .locked)
        #expect(session.biometricOffer == nil)
    }

    @Test("Locked, a password typed and left there is cleared; an opening under way is not stopped")
    func notOpen() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let database = try UnlockModelTests.database()
        let (gate, open) = AsyncStream<Void>.makeStream()
        let session = VaultSession(vaults: VaultsModelTests.patient(sandbox.store), unlock: UnlockModel { _, _ in
            for await _ in gate {}
            return .success(.inMemory(database))
        })
        session.lockWhenIdle()
        #expect(session.unlock.phase == .noFile)
        session.picked(try sandbox.file("A.kdbx"))
        session.unlock.password = "typed"
        session.lockWhenIdle()
        #expect(session.unlock.password.isEmpty)
        session.unlock.unlock()
        session.lockWhenIdle()
        #expect(session.unlock.phase == .opening)
        open.finish()
        await session.unlock.openTask?.value
        #expect(session.isOpened)
    }

    @Test("A delete waiting for its answer goes with the lock, as does a message: answered later, it deletes nothing",
          arguments: [false, true])
    func deleteWaiting(opensAgain: Bool) async throws {
        let fixture = try await PlacesModelTests.fixture(binIsOff: true)
        fixture.places.startDelete(.object(.entry(fixture.inA)))
        let asked = try #require(fixture.places.question)
        fixture.places.say(.refused(.gone))
        #expect(fixture.places.notice != nil)
        fixture.session.lockWhenIdle()
        #expect(fixture.places.question == nil && fixture.places.notice == nil)
        if opensAgain { await VaultSessionTests.unlockAndWait(fixture.session) }
        fixture.places.deleteForGood(asked)
        await fixture.places.next?.value
        #expect(!opensAgain || fixture.unlock.database?.entry(fixture.inA) != nil, "nothing deleted")
        #expect(fixture.places.question == nil && fixture.places.notice == nil)
    }
}

/// A clock that never waits: during each sleep it plays the next step, then wakes at the deadline; it ends as a cancelled
/// task does once every step was played.
private final class PlayedClock: Clock, @unchecked Sendable {
    typealias Instant = ContinuousClock.Instant
    private(set) var now = IdleLockTests.start
    private(set) var waits: [Instant] = []
    private var steps: [@MainActor () -> Void]
    var minimumResolution: Duration { .zero }

    init(_ steps: [@MainActor () -> Void]) { self.steps = steps }

    func sleep(until deadline: Instant, tolerance: Duration?) async throws {
        waits.append(deadline)
        guard !steps.isEmpty else { throw CancellationError() }
        await steps.removeFirst()()
        now = max(now, deadline)
    }
}
