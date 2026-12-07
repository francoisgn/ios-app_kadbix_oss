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
        session.scenePhaseChanged(.active, at: Self.at(20).advanced(by: AutoLock.defaultDelay))
        #expect(session.unlock.phase == .locked)
        await VaultSessionTests.unlockAndWait(session)
        #expect(session.hasOpenVault)
        session.deviceLocked()
        #expect(session.unlock.phase == .locked)
    }

    @Test("Auto-lock cancels an open in progress and clears a typed password that was never submitted")
    func lockWhileOpeningOrTyping() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let outline = try UnlockModelTests.outline()
        let unlock = UnlockModel { _, _ in
            try? await Task.sleep(for: .seconds(30))
            return .success(outline)
        }
        let session = VaultSession(vaults: VaultsModel(store: sandbox.store), unlock: unlock)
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
    @Test("The background task is ended by end() and when its owner goes away (never left running)")
    func graceLifecycle() {
        let grace = BackgroundGrace()
        grace.apply(.begin)
        #expect(grace.isRunning)
        grace.apply(.begin)
        grace.apply(.end)
        #expect(!grace.isRunning)
        grace.apply(.end)
        var owned: BackgroundGrace? = BackgroundGrace()
        owned?.apply(.begin)
        #expect(owned?.isRunning == true)
        owned = nil  // isolated deinit ends the task; a leaked task would trip UIKit's background-task assertion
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
