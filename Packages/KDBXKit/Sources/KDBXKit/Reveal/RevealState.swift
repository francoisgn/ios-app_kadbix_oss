// SPDX-License-Identifier: MPL-2.0

/// How an eye button shows a hidden value (#167, owner feedback F24): for 30 seconds, or until tapped again. Owner
/// decision (docs/DECISIONS.md `entry.reveal_default`): temporary by default, the toggle chosen in Settings.
/// Stored as a word; a missing, unknown or damaged value reads as the default (tolerant read: a value written by a
/// later version never breaks this one, AGENTS.md persistence rule).
public enum RevealMode: String, CaseIterable, Sendable {
    /// Shown for `temporaryDuration`, then hidden again.
    case temporary
    /// Shown until the eye is tapped again.
    case toggle

    /// The default mode, and the reading of a missing or unknown stored value: temporary.
    public static let standard = RevealMode.temporary
    /// How long a temporary reveal lasts (owner feedback F24, « affichage temporaire (30 s) »).
    public static let temporaryDuration = Duration.seconds(30)

    /// The value to store.
    public var storedValue: String { rawValue }

    /// The stored mode, or the default: only one of the exact words counts.
    public init(stored: Any?) {
        guard let word = stored as? String, let mode = RevealMode(rawValue: word) else {
            self = .standard
            return
        }
        self = mode
    }
}

/// Which hidden values are shown in clear, and until when (#167). A pure state machine: every instant comes from the
/// caller (an injected clock), so the 30 s expiry is tested without waiting. The screen waits for `deadline` and then
/// calls `expire(at:)`; it calls `hideAll()` when the entry closes, the vault locks or closes, or the app leaves the
/// foreground. After `hideAll()` there is no deadline: the screen's pending timer has nothing left to wait for.
/// `ContinuousClock` keeps counting while the device sleeps (Swift standard library), so sleep never stretches a reveal.
public struct RevealState<Key: Hashable & Sendable>: Equatable, Sendable {
    /// An instant of `ContinuousClock`, which keeps counting while the device sleeps.
    public typealias Instant = ContinuousClock.Instant

    /// The values shown, each with the instant it hides (nil: toggled, shown until tapped again).
    private var shown: [Key: Instant?] = [:]
    /// The last edit of each shown value, while it is shown (the editor reports it). Kept only for shown values and
    /// dropped when they hide, to hold nothing stale; an older edit could not spare anything anyway, since it precedes
    /// the reveal whose deadline it is compared with.
    private var editedAt: [Key: Instant] = [:]

    /// Nothing shown.
    public init() {}

    /// Whether the value is shown in clear.
    public func isShown(_ key: Key) -> Bool {
        shown.keys.contains(key)
    }

    /// Whether any value is shown in clear.
    public var isAnyShown: Bool { !shown.isEmpty }

    /// The next instant a value hides on its own; nil when nothing is waiting.
    public var deadline: Instant? {
        shown.values.compactMap { $0 }.min()
    }

    /// The eye button: shows a hidden value (for 30 s in the temporary mode), or hides a shown one.
    public mutating func toggle(_ key: Key, mode: RevealMode, at now: Instant) {
        if isShown(key) {
            hide(key)
        } else {
            // `updateValue`, not a subscript: assigning nil through the subscript would remove the key.
            shown.updateValue(mode == .temporary ? now.advanced(by: RevealMode.temporaryDuration) : nil, forKey: key)
        }
    }

    /// Shows a value the user types into an empty hidden field, so it never sits in a secure field: always for 30 s,
    /// whatever mode the eye button is in, since the user did not tap it. A value already shown keeps its time.
    public mutating func showWhileTyped(_ key: Key, at now: Instant) {
        if !isShown(key) { toggle(key, mode: .temporary, at: now) }
    }

    /// Hides the values whose time is up at `now`, except `spared`, the value being edited (its field has focus), when
    /// it was edited in the last 30 s: hiding it would swap its text field for a secure one under the user's fingers
    /// (review round 1 of #216). It then hides 30 s after its last edit instead; a focused value left idle hides on
    /// time, so a shown secret always has a bound (review round 2 of #216).
    public mutating func expire(at now: Instant, sparing spared: Key? = nil) {
        for (key, hidesAt) in shown {
            guard let hidesAt, hidesAt <= now else { continue }
            if key == spared, let edited = editedAt[key], edited.advanced(by: RevealMode.temporaryDuration) > now {
                shown.updateValue(edited.advanced(by: RevealMode.temporaryDuration), forKey: key)
            } else {
                hide(key)
            }
        }
    }

    /// The user changed a shown value at `now`; an edit of a hidden value counts for nothing.
    public mutating func edited(_ key: Key, at now: Instant) {
        guard isShown(key) else { return }
        editedAt[key] = now
    }

    /// Hides one value, and forgets its deadline and its last edit.
    public mutating func hide(_ key: Key) {
        shown.removeValue(forKey: key)
        editedAt.removeValue(forKey: key)
    }

    /// Hides every value at once, and leaves nothing to wait for.
    public mutating func hideAll() {
        shown.removeAll()
        editedAt.removeAll()
    }
}

extension RevealState {
    /// The screen's timer (#167): waits on `clock` until `deadline`, then gives the instant to `expire(at:)` at, the
    /// deadline itself at least, so a clock that wakes early never leaves a value shown. Nil when nothing waits or
    /// the wait was cancelled (`Clock.sleep(until:tolerance:)` throws when the task is cancelled, Swift standard
    /// library): the screen then expires nothing. The clock is injected: `ContinuousClock` in the app.
    public static func waitForDeadline<C: Clock>(_ deadline: Instant?, clock: C) async -> Instant?
    where C.Instant == Instant {
        guard let deadline else { return nil }
        do {
            try await clock.sleep(until: deadline, tolerance: nil)
        } catch {
            return nil
        }
        return Swift.max(clock.now, deadline)
    }
}
