// SPDX-License-Identifier: MPL-2.0
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// While a vault is open and the app is in the background, a short background task keeps the app running, so it can
/// still receive `protectedDataWillBecomeUnavailableNotification` when the device locks and lock the vault (review
/// round 1: a suspended app receives no notification). The rule is here, tested; `BackgroundGrace` applies it.
enum GraceRule {
    enum Action: Equatable {
        case begin
        case end
        case none
    }

    /// What a new scene phase does to the task.
    static func action(for phase: ScenePhase, hasOpenVault: Bool) -> Action {
        switch phase {
        case .background: hasOpenVault ? .begin : .none
        case .active: .end
        default: .none
        }
    }
}

#if os(iOS)
/// Source: `UIApplication.beginBackgroundTask(withName:expirationHandler:)`, "Marks the start of a task that should
/// continue if the app enters the background"; the expiration handler must end the task, or the system ends the app
/// (UIKit, read 2026-12-07). Delivery of the device-lock notification is to be confirmed on a device (#32).
@MainActor
final class BackgroundGrace {
    /// Shared with the expiration handler, which ends the task even when this object is gone (review round 2).
    private final class Token: @unchecked Sendable {
        var id = UIBackgroundTaskIdentifier.invalid
    }

    private var token: Token?

    var isRunning: Bool { token != nil }

    func apply(_ action: GraceRule.Action) {
        switch action {
        case .begin: begin()
        case .end: end()
        case .none: break
        }
    }

    func begin() {
        guard token == nil else { return }
        let token = Token()
        token.id = UIApplication.shared.beginBackgroundTask(withName: "Kadbix.deviceLock") {
            MainActor.assumeIsolated { Self.finish(token) }
        }
        self.token = token
    }

    func end() {
        guard let token else { return }
        Self.finish(token)
        self.token = nil
    }

    isolated deinit {
        end()
    }

    private static func finish(_ token: Token) {
        guard token.id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(token.id)
        token.id = .invalid
    }
}
#endif
