// SPDX-License-Identifier: MPL-2.0
import Foundation

/// When an open vault locks because nobody uses the app (#331, docs/DECISIONS.md `security.idle_lock`): 5 minutes without a
/// touch or a key. It covers what `AutoLock` cannot see: an iPad window moved aside by the Home gesture, or beside another
/// app, stays `active`, and the system tells the app nothing (measured on #331). One per window: each has its own vault.
/// Time is `ContinuousClock`'s, as in `AutoLock`: it goes on while the device sleeps.
@MainActor
final class IdleLock {
    typealias Instant = ContinuousClock.Instant

    static let delay = Duration.seconds(300)

    private(set) var lastActivity: Instant
    private let lock: @MainActor () -> Void

    init(now: Instant = .now, lock: @escaping @MainActor () -> Void) {
        lastActivity = now
        self.lock = lock
    }

    /// The user did something in the window. Too late, the time was up before the app heard of it (it was stalled, or
    /// suspended): the vault locks, it does not get 5 more minutes.
    func activity(at now: Instant = .now) {
        lockIfDue(at: now)
        lastActivity = now
    }

    /// The 5 minutes start now, whatever came before: a vault just opened, however long that took.
    func restart(at now: Instant = .now) {
        lastActivity = now
    }

    /// Locks each time the 5 minutes run out, until the task is cancelled (the window goes).
    func run<C: Clock & Sendable>(clock: C) async where C.Instant == Instant {
        while !Task.isCancelled {
            do {
                try await clock.sleep(until: lastActivity.advanced(by: Self.delay), tolerance: nil)
            } catch {
                return
            }
            lockIfDue(at: clock.now)
        }
    }

    private func lockIfDue(at now: Instant) {
        guard lastActivity.duration(to: now) >= Self.delay else { return }
        lastActivity = now
        lock()
    }
}

extension VaultSession {
    /// Nobody used the window for 5 minutes: an open vault locks as when it locks by itself, a save under way or a question on
    /// screen included; a password typed and left there is cleared, in the sheet of a new vault too, with its key (LOT-043).
    /// An opening under way is not stopped: it shows nothing.
    func lockWhenIdle() {
        guard isOpened || !unlock.password.isEmpty || creation?.holdsSecret == true || created != nil else { return }
        lockByItself()
    }
}
