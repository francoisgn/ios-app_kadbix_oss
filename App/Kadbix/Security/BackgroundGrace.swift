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
    /// Starts a task: its name and the expiration handler; returns its identifier (UIKit in the app, a fake in tests).
    typealias Begin = @MainActor (String, @escaping @MainActor @Sendable () -> Void) -> UIBackgroundTaskIdentifier
    /// Ends a task.
    typealias End = @MainActor @Sendable (UIBackgroundTaskIdentifier) -> Void

    /// Shared with the expiration handler, which ends the task even when this object is gone (review round 2).
    @MainActor
    private final class Token {
        var id = UIBackgroundTaskIdentifier.invalid
    }

    private let beginTask: Begin
    private let endTask: End
    private let name: String
    /// Called when the time is up, before the task ends.
    private let expired: @MainActor @Sendable () -> Void
    private var token: Token?

    /// True while a task runs (false again once ended or expired).
    var isRunning: Bool { token?.id != nil && token?.id != .invalid }

    init(
        name: String = "Kadbix.deviceLock", expired: @escaping @MainActor @Sendable () -> Void = {},
        begin: @escaping Begin = { UIApplication.shared.beginBackgroundTask(withName: $0, expirationHandler: $1) },
        end: @escaping End = { UIApplication.shared.endBackgroundTask($0) }
    ) {
        self.name = name
        self.expired = expired
        beginTask = begin
        endTask = end
    }

    func apply(_ action: GraceRule.Action) {
        switch action {
        case .begin: begin()
        case .end: end()
        case .none: break
        }
    }

    func begin() {
        guard !isRunning else { return }
        let token = Token()
        let endTask = endTask
        let expired = expired
        token.id = beginTask(name) {
            expired()
            Self.finish(token, endTask)
        }
        self.token = token
    }

    func end() {
        guard let token else { return }
        Self.finish(token, endTask)
        self.token = nil
    }

    isolated deinit {
        end()
    }

    private static func finish(_ token: Token, _ endTask: End) {
        guard token.id != .invalid else { return }
        endTask(token.id)
        token.id = .invalid
    }
}
#endif
