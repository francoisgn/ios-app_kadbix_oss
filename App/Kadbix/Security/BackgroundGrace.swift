// SPDX-License-Identifier: MPL-2.0
#if os(iOS)
import UIKit

/// While a vault is open and the app is in the background, a short background task keeps the app running, so it can
/// still receive `protectedDataWillBecomeUnavailableNotification` when the device locks and lock the vault (review
/// round 1: a suspended app receives no notification). Source: `UIApplication.beginBackgroundTask(withName:
/// expirationHandler:)`, "Marks the start of a task that should continue if the app enters the background"; the
/// expiration handler runs "shortly before the app's remaining background time reaches 0" and must end the task
/// (UIKit, read 2026-12-07). Delivery on a device lock is to be confirmed on a device (#32).
@MainActor
final class BackgroundGrace {
    private var task = UIBackgroundTaskIdentifier.invalid

    var isRunning: Bool { task != .invalid }

    func begin() {
        guard task == .invalid else { return }
        task = UIApplication.shared.beginBackgroundTask(withName: "Kadbix.deviceLock") { [weak self] in
            MainActor.assumeIsolated { self?.end() }
        }
    }

    func end() {
        guard task != .invalid else { return }
        UIApplication.shared.endBackgroundTask(task)
        task = .invalid
    }
}
#endif
