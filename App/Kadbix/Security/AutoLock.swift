// SPDX-License-Identifier: MPL-2.0
import Foundation
import SwiftUI

/// When an open vault locks by itself (LOT-023, #32; AGENTS.md §3.8). Only time spent in the background counts: the
/// app switcher or Control Center (scene `inactive`) never locks. Source: Apple, `ScenePhase` — `.background`:
/// "The scene isn't currently visible in the UI"; `.inactive`: "The scene is in the foreground but should pause its
/// work" (SwiftUI, read 2026-12-07). Time is measured with `ContinuousClock`, "a clock that measures time that always
/// increments and does not stop incrementing while the system is asleep" (Swift standard library, read 2026-12-07):
/// changing the date in Settings cannot shorten the time away (review round 1). Delays: owner decision 2026-12-09
/// (#32, docs/DECISIONS.md `security.autolock_delay`).
@MainActor
final class AutoLock {
    /// Delay after leaving the app when Face ID / Touch ID can reopen the vault (a quick round trip costs a glance).
    static let biometricDelay = Duration.seconds(30)
    /// Delay after leaving the app when reopening needs the password.
    static let passwordDelay = Duration.seconds(60)

    /// The delay for the open vault: shorter when biometrics can reopen it.
    static func delay(canReopenWithBiometrics: Bool) -> Duration {
        canReopenWithBiometrics ? biometricDelay : passwordDelay
    }

    /// The delay in force; the session sets it when the app leaves, from the vault that is open then.
    var delay: Duration
    /// When the app entered the background, while it is away.
    private(set) var leftAt: ContinuousClock.Instant?

    init(delay: Duration = AutoLock.passwordDelay) {
        self.delay = delay
    }

    /// Takes a new scene phase; true when the open vault must lock now.
    func handle(_ phase: ScenePhase, at now: ContinuousClock.Instant) -> Bool {
        switch phase {
        case .background:
            // The first background counts: a second one (background → inactive → background) keeps the start.
            if leftAt == nil { leftAt = now }
            return delay <= .zero
        case .active:
            defer { leftAt = nil }
            guard let leftAt else { return false }
            return leftAt.duration(to: now) >= delay
        default:
            return false
        }
    }
}

/// The app-switcher cover (AGENTS.md §3.8: "the app switcher shows no secret"): up whenever the scene is not active,
/// so the system's snapshot, taken after the scene leaves `active`, shows the cover and never a vault.
enum PrivacyCover {
    static func covers(_ phase: ScenePhase) -> Bool {
        phase != .active
    }
}
