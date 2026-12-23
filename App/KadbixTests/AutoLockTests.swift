// SPDX-License-Identifier: MPL-2.0
import Foundation
import SwiftUI
import Testing
#if os(iOS)
import UIKit
#endif
@testable import Kadbix

/// LOT-023 (#32): when an open vault locks, and when the screen is covered for the app switcher.
@MainActor
@Suite("Auto-lock and privacy cover", .timeLimit(.minutes(1)))
struct AutoLockTests {
    static let start = ContinuousClock.now

    static func at(_ seconds: Int) -> ContinuousClock.Instant {
        start.advanced(by: .seconds(seconds))
    }

    @Test("Back before the delay: still open; back after it: locked; the clock counts from entering the background")
    func backgroundDelay() {
        let policy = AutoLock(delay: .seconds(60))
        #expect(!policy.handle(.inactive, at: Self.at(0)))
        #expect(!policy.handle(.background, at: Self.at(0)))
        #expect(!policy.handle(.inactive, at: Self.at(59)))
        #expect(!policy.handle(.active, at: Self.at(59)), "59 s away: still open")
        #expect(!policy.handle(.background, at: Self.at(100)))
        #expect(policy.handle(.active, at: Self.at(160)), "60 s away: locked")
    }

    @Test("A second background (background, inactive, background) keeps the first start")
    func secondBackgroundKeepsStart() {
        let policy = AutoLock(delay: .seconds(60))
        #expect(!policy.handle(.background, at: Self.at(0)))
        #expect(!policy.handle(.inactive, at: Self.at(40)))
        #expect(!policy.handle(.background, at: Self.at(41)))
        #expect(policy.handle(.active, at: Self.at(70)), "70 s since the app first left")
    }

    @Test("Only time in the background counts: the app switcher or Control Center (inactive) never locks")
    func inactiveOnly() {
        let policy = AutoLock(delay: .seconds(60))
        #expect(!policy.handle(.inactive, at: Self.at(0)))
        #expect(!policy.handle(.active, at: Self.at(3_600)))
    }

    @Test("Coming back resets the clock: a later inactive-only pause does not lock")
    func returnResets() {
        let policy = AutoLock(delay: .seconds(60))
        #expect(!policy.handle(.background, at: Self.at(0)))
        #expect(!policy.handle(.active, at: Self.at(10)))
        #expect(!policy.handle(.inactive, at: Self.at(20)))
        #expect(!policy.handle(.active, at: Self.at(3_600)))
    }

    @Test("A delay of zero locks as soon as the app enters the background")
    func immediate() {
        let policy = AutoLock(delay: .zero)
        #expect(policy.handle(.background, at: Self.at(0)))
    }

    @Test("Delay: 30 s when Face ID / Touch ID can reopen the vault, 60 s when it needs the password (owner, #32)")
    func delays() {
        #expect(AutoLock.delay(canReopenWithBiometrics: true) == .seconds(30))
        #expect(AutoLock.delay(canReopenWithBiometrics: false) == .seconds(60))
    }

    @Test("The session picks the delay from the open vault: biometrics on → 30 s, password → 60 s, biometry off → 60 s")
    func sessionDelayFollowsBiometrics() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let store = BiometricUnlockTests.FakeStore()
        let session = try BiometricUnlockTests.session(sandbox, store: store)
        session.picked(try sandbox.file("A.kdbx"))
        await BiometricUnlockTests.unlock(session, with: "right")
        // Password only (the offer still up): 31 s away stays open, 60 s locks.
        session.scenePhaseChanged(.background, at: Self.at(0))
        session.scenePhaseChanged(.active, at: Self.at(31))
        #expect(session.hasOpenVault, "password vault: 31 s is within 60 s")
        session.scenePhaseChanged(.background, at: Self.at(40))
        session.scenePhaseChanged(.active, at: Self.at(100))
        #expect(session.unlock.phase == .locked, "password vault: 60 s locks")
        // Biometrics accepted on the next unlock: 30 s locks.
        await BiometricUnlockTests.unlock(session, with: "right")
        session.acceptBiometricOffer()
        session.scenePhaseChanged(.background, at: Self.at(200))
        session.scenePhaseChanged(.active, at: Self.at(229))
        #expect(session.hasOpenVault, "biometric vault: 29 s is within 30 s")
        session.scenePhaseChanged(.background, at: Self.at(300))
        session.scenePhaseChanged(.active, at: Self.at(330))
        #expect(session.unlock.phase == .locked, "biometric vault: 30 s locks")
        // Biometry turned off on the device: the password is needed again, so 60 s.
        await BiometricUnlockTests.unlock(session, with: "right")
        store.kind = nil
        session.scenePhaseChanged(.background, at: Self.at(400))
        session.scenePhaseChanged(.active, at: Self.at(431))
        #expect(session.hasOpenVault, "biometry unavailable: 31 s is within 60 s")
        session.scenePhaseChanged(.background, at: Self.at(440))
        session.scenePhaseChanged(.active, at: Self.at(500))
        #expect(session.unlock.phase == .locked, "biometry unavailable: 60 s locks")
    }

    @Test("Face ID declined (opted out): the password is needed, so 60 s")
    func declinedKeepsPasswordDelay() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let store = BiometricUnlockTests.FakeStore()
        let session = try BiometricUnlockTests.session(sandbox, store: store)
        session.picked(try sandbox.file("A.kdbx"))
        await BiometricUnlockTests.unlock(session, with: "right")
        session.declineBiometricOffer()
        #expect(session.vaults.library.records.first?.biometrics == .declined)
        session.scenePhaseChanged(.background, at: Self.at(0))
        session.scenePhaseChanged(.active, at: Self.at(31))
        #expect(session.hasOpenVault, "declined: 31 s is within 60 s")
        session.scenePhaseChanged(.background, at: Self.at(40))
        session.scenePhaseChanged(.active, at: Self.at(100))
        #expect(session.unlock.phase == .locked, "declined: 60 s locks")
    }

    @Test("The delay chosen when the app first leaves holds through a second background (inactive in between)")
    func delayFixedAtFirstBackground() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let store = BiometricUnlockTests.FakeStore()
        let session = try BiometricUnlockTests.session(sandbox, store: store)
        session.picked(try sandbox.file("A.kdbx"))
        await BiometricUnlockTests.unlock(session, with: "right")
        session.acceptBiometricOffer()
        session.scenePhaseChanged(.background, at: Self.at(0))
        // Biometry goes away while the app is away: a second background must not re-choose 60 s.
        store.kind = nil
        session.scenePhaseChanged(.inactive, at: Self.at(5))
        session.scenePhaseChanged(.background, at: Self.at(6))
        session.scenePhaseChanged(.active, at: Self.at(30))
        #expect(session.unlock.phase == .locked, "30 s chosen at the first background still applies")
    }

    @Test("The cover is up whenever the scene is not active")
    func cover() {
        #expect(!PrivacyCover.covers(.active))
        #expect(PrivacyCover.covers(.inactive))
        #expect(PrivacyCover.covers(.background))
    }

    @Test("The session locks an open vault when the policy says so, and when the device locks")
    func sessionLocks() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let session = try VaultSessionTests.session(sandbox)
        session.picked(try sandbox.file("A.kdbx"))
        await VaultSessionTests.unlockAndWait(session)
        #expect(session.hasOpenVault)
        session.scenePhaseChanged(.background, at: Self.at(0))
        session.scenePhaseChanged(.active, at: Self.at(10))
        #expect(session.hasOpenVault, "back within the delay")
        session.scenePhaseChanged(.background, at: Self.at(20))
        session.scenePhaseChanged(.active, at: Self.at(20).advanced(by: AutoLock.passwordDelay))
        #expect(session.unlock.phase == .locked)
        await VaultSessionTests.unlockAndWait(session)
        #expect(session.hasOpenVault)
        session.deviceLocked()
        #expect(session.unlock.phase == .locked)
    }

    @Test("Auto-lock cancels an open in progress and clears a typed password that was never submitted")
    func lockWhileOpeningOrTyping() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let database = try UnlockModelTests.database()
        let unlock = UnlockModel { _, _ in
            try? await Task.sleep(for: .seconds(30))
            return .success(.inMemory(database))
        }
        let session = VaultSession(vaults: VaultsModelTests.patient(sandbox.store), unlock: unlock)
        session.picked(try sandbox.file("A.kdbx"))
        session.unlock.unlock()
        #expect(session.unlock.phase == .opening)
        session.deviceLocked()
        #expect(session.unlock.phase == .locked)
        await session.unlock.openTask?.value
        #expect(session.unlock.phase == .locked, "the cancelled open does not come back")
        session.unlock.password = "typed, never submitted"
        session.deviceLocked()
        #expect(session.unlock.password.isEmpty)
    }

    @Test("Background task: begins on background with a vault open, never without one, ends when active again")
    func graceRule() {
        #expect(GraceRule.action(for: .background, hasOpenVault: true) == .begin)
        #expect(GraceRule.action(for: .background, hasOpenVault: false) == .none)
        #expect(GraceRule.action(for: .inactive, hasOpenVault: true) == .none)
        #expect(GraceRule.action(for: .active, hasOpenVault: true) == .end)
        #expect(GraceRule.action(for: .active, hasOpenVault: false) == .end)
    }

    #if os(iOS)
    /// Records the background tasks a `BackgroundGrace` begins and ends, and keeps their expiration handlers.
    @MainActor
    final class FakeTasks {
        var begun: [UIBackgroundTaskIdentifier] = []
        var ended: [UIBackgroundTaskIdentifier] = []
        var expirations: [@MainActor @Sendable () -> Void] = []

        func grace() -> BackgroundGrace {
            BackgroundGrace(
                begin: { [self] _, expire in
                    let id = UIBackgroundTaskIdentifier(rawValue: begun.count + 1)
                    begun.append(id)
                    expirations.append(expire)
                    return id
                },
                end: { [self] id in MainActor.assumeIsolated { ended.append(id) } })
        }
    }

    @Test("The background task ends with end(), when its owner goes away, and once when the system expires it")
    func graceLifecycle() {
        let tasks = FakeTasks()
        let grace = tasks.grace()
        grace.apply(.begin)
        grace.apply(.begin)
        #expect(tasks.begun.count == 1, "one task at a time")
        grace.apply(.end)
        #expect(tasks.ended == tasks.begun)
        #expect(!grace.isRunning)

        var owned: BackgroundGrace? = tasks.grace()
        owned?.apply(.begin)
        owned = nil
        #expect(tasks.ended.count == 2, "ended when its owner went away (iPad window closed)")

        let expiring = tasks.grace()
        expiring.apply(.begin)
        tasks.expirations.last?()
        #expect(tasks.ended.count == 3)
        #expect(!expiring.isRunning, "expired: a new background can start a new task")
        expiring.apply(.end)
        #expect(tasks.ended.count == 3, "never ended twice")
        expiring.apply(.begin)
        #expect(tasks.begun.count == 4)
        expiring.apply(.end)
    }

    @Test("The cover window shows above alerts while not active, and goes away when active again")
    func coverWindow() throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let cover = PrivacyCoverWindow()
        cover.update(.inactive)
        #expect(!cover.isShown, "no scene yet: nothing to cover")
        cover.scene = scene
        cover.update(.inactive)
        #expect(cover.isShown)
        #expect((cover.windowLevel ?? .normal) > .alert)
        cover.update(.background)
        #expect(cover.isShown)
        cover.update(.active)
        #expect(!cover.isShown)
    }
    #endif
}
