// SPDX-License-Identifier: MPL-2.0
import Foundation
import SwiftUI

/// When an open vault locks by itself (LOT-023, #32; AGENTS.md §3.8). Only time spent in the background counts: the
/// app switcher or Control Center (scene `inactive`) never locks. Source: Apple, `ScenePhase` — `.background`:
/// "The scene isn't currently visible in the UI"; `.inactive`: "The scene is in the foreground but should pause its
/// work" (SwiftUI, read 2026-12-07). The delay is provisional until the owner decides (#32).
@MainActor
final class AutoLock {
    /// Default delay after leaving the app (provisional, #32).
    static let defaultDelay: TimeInterval = 60

    let delay: TimeInterval
    /// When the app entered the background, while it is away.
    private(set) var leftAt: Date?

    init(delay: TimeInterval = AutoLock.defaultDelay) {
        self.delay = delay
    }

    /// Takes a new scene phase; true when the open vault must lock now.
    func handle(_ phase: ScenePhase, at now: Date) -> Bool {
        switch phase {
        case .background:
            if leftAt == nil { leftAt = now }
            return delay <= 0
        case .active:
            defer { leftAt = nil }
            guard let leftAt else { return false }
            let away = now.timeIntervalSince(leftAt)
            // A clock set back while away gives a negative time: not trusted, lock.
            return away < 0 || away >= delay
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
