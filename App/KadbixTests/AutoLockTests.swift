// SPDX-License-Identifier: MPL-2.0
import Foundation
import SwiftUI
import Testing
@testable import Kadbix

/// LOT-023 (#32): when an open vault locks, and when the screen is covered for the app switcher.
@MainActor
@Suite("Auto-lock and privacy cover", .timeLimit(.minutes(1)))
struct AutoLockTests {
    static let start = Date(timeIntervalSinceReferenceDate: 10_000)

    @Test("Back before the delay: still open; back after it: locked; the clock counts from entering the background")
    func backgroundDelay() {
        let policy = AutoLock(delay: 60)
        #expect(!policy.handle(.inactive, at: Self.start))
        #expect(!policy.handle(.background, at: Self.start))
        #expect(!policy.handle(.inactive, at: Self.start.addingTimeInterval(59)))
        #expect(!policy.handle(.active, at: Self.start.addingTimeInterval(59)), "59 s away: still open")
        #expect(!policy.handle(.background, at: Self.start.addingTimeInterval(100)))
        #expect(policy.handle(.active, at: Self.start.addingTimeInterval(160)), "60 s away: locked")
    }

    @Test("Only time in the background counts: the app switcher or Control Center (inactive) never locks")
    func inactiveOnly() {
        let policy = AutoLock(delay: 60)
        #expect(!policy.handle(.inactive, at: Self.start))
        #expect(!policy.handle(.active, at: Self.start.addingTimeInterval(3_600)))
    }

    @Test("A delay of zero locks as soon as the app enters the background")
    func immediate() {
        let policy = AutoLock(delay: 0)
        #expect(policy.handle(.background, at: Self.start))
    }

    @Test("A clock set back while away (time zone, manual change) still locks: negative elapsed time is not trusted")
    func clockSetBack() {
        let policy = AutoLock(delay: 60)
        #expect(!policy.handle(.background, at: Self.start))
        #expect(policy.handle(.active, at: Self.start.addingTimeInterval(-3_600)))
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
        guard case .opened = session.unlock.phase else { Issue.record("not opened"); return }
        session.scenePhaseChanged(.background, at: Self.start)
        session.scenePhaseChanged(.active, at: Self.start.addingTimeInterval(10))
        guard case .opened = session.unlock.phase else { Issue.record("locked too early"); return }
        session.scenePhaseChanged(.background, at: Self.start.addingTimeInterval(20))
        session.scenePhaseChanged(.active, at: Self.start.addingTimeInterval(20 + AutoLock.defaultDelay))
        #expect(session.unlock.phase == .locked)
        await VaultSessionTests.unlockAndWait(session)
        guard case .opened = session.unlock.phase else { Issue.record("not reopened"); return }
        session.deviceLocked()
        #expect(session.unlock.phase == .locked)
    }
}
