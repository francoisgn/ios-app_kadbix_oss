// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit
import Testing

/// #167 (owner feedback F24): a hidden value is shown in clear by its eye button, for 30 s by default or until tapped
/// again (docs/DECISIONS.md `entry.reveal_default`), and hidden at once when the entry closes, the vault locks or the
/// app leaves the foreground, with no timer left pending. The clock is injected: every instant is given.
@Suite("Reveal state")
struct RevealStateTests {
    let start = ContinuousClock.now

    func at(_ seconds: Double) -> ContinuousClock.Instant {
        start.advanced(by: .seconds(seconds))
    }

    @Test("Temporary: shown at once, hidden again 30 s later, not a moment before")
    func temporaryExpires() {
        var state = RevealState<Int>()
        state.toggle(1, mode: .temporary, at: at(0))
        #expect(state.isShown(1))
        #expect(state.deadline == at(30))
        state.expire(at: at(29.999))
        #expect(state.isShown(1), "29.999 s: still shown")
        state.expire(at: at(30))
        #expect(!state.isShown(1), "30 s: hidden")
        #expect(state.deadline == nil, "no timer left")
        #expect(!state.isAnyShown)
    }

    @Test("Temporary: a second tap hides before the 30 s, and the timer goes with it")
    func temporarySecondTapHides() {
        var state = RevealState<Int>()
        state.toggle(1, mode: .temporary, at: at(0))
        state.toggle(1, mode: .temporary, at: at(5))
        #expect(!state.isShown(1))
        #expect(state.deadline == nil)
    }

    @Test("Toggle: shown until tapped again, whatever the time")
    func toggleStays() {
        var state = RevealState<Int>()
        state.toggle(1, mode: .toggle, at: at(0))
        #expect(state.isShown(1))
        #expect(state.deadline == nil, "nothing to wait for")
        state.expire(at: at(3_600))
        #expect(state.isShown(1), "an hour later: still shown")
        state.toggle(1, mode: .toggle, at: at(3_601))
        #expect(!state.isShown(1))
    }

    @Test("Hide all: every value hidden at once, temporary or toggled, and no timer pending", arguments: RevealMode.allCases)
    func hideAll(mode: RevealMode) {
        var state = RevealState<Int>()
        state.toggle(1, mode: mode, at: at(0))
        state.toggle(2, mode: .temporary, at: at(1))
        state.hideAll()
        #expect(!state.isShown(1))
        #expect(!state.isShown(2))
        #expect(!state.isAnyShown)
        #expect(state.deadline == nil, "the pending timer is cancelled")
        state.expire(at: at(60))
        #expect(!state.isAnyShown)
    }

    @Test("Several values: the timer waits for the first to expire, and expiry hides only the expired ones")
    func severalValues() {
        var state = RevealState<String>()
        state.toggle("a", mode: .temporary, at: at(0))
        state.toggle("b", mode: .temporary, at: at(10))
        state.toggle("c", mode: .toggle, at: at(12))
        #expect(state.deadline == at(30))
        state.expire(at: at(30))
        #expect(!state.isShown("a"))
        #expect(state.isShown("b"))
        #expect(state.isShown("c"))
        #expect(state.deadline == at(40))
        state.expire(at: at(40))
        #expect(!state.isShown("b"))
        #expect(state.isShown("c"), "a toggled value is not hidden by another value's timer")
        #expect(state.deadline == nil)
    }

    @Test("Shown again after it expired: a fresh 30 s from the new tap")
    func revealAgain() {
        var state = RevealState<Int>()
        state.toggle(1, mode: .temporary, at: at(0))
        state.expire(at: at(30))
        state.toggle(1, mode: .temporary, at: at(100))
        #expect(state.isShown(1))
        #expect(state.deadline == at(130))
    }

    @Test("Hide one value: the others stay")
    func hideOne() {
        var state = RevealState<Int>()
        state.toggle(1, mode: .temporary, at: at(0))
        state.toggle(2, mode: .toggle, at: at(0))
        state.hide(1)
        #expect(!state.isShown(1))
        #expect(state.isShown(2))
        #expect(state.deadline == nil)
    }

    @Test("A focused value edited in the last 30 s is spared: shown until 30 s after its last edit, then hidden")
    func sparedWhileEdited() {
        var state = RevealState<Int>()
        state.toggle(1, mode: .temporary, at: at(0))
        state.toggle(2, mode: .temporary, at: at(0))
        state.edited(1, at: at(20))
        state.edited(2, at: at(20))
        state.expire(at: at(30), sparing: 1)
        #expect(state.isShown(1), "focused and edited 10 s ago: stays shown")
        #expect(!state.isShown(2), "edited but not focused: hides on time")
        #expect(state.deadline == at(50), "30 s after the last edit, so the timer runs again")
        state.expire(at: at(49), sparing: 1)
        #expect(state.isShown(1), "before the new deadline")
        state.expire(at: at(50), sparing: 1)
        #expect(!state.isShown(1), "still focused, but no edit for 30 s: hidden")
        #expect(state.deadline == nil)
    }

    @Test("A focused value left idle hides at its deadline: sparing has a bound (review round 2 of #216)")
    func focusedIdleHides() {
        var state = RevealState<Int>()
        state.toggle(1, mode: .temporary, at: at(0))
        state.expire(at: at(30), sparing: 1)
        #expect(!state.isShown(1), "never edited")
        state.toggle(1, mode: .temporary, at: at(40))
        state.edited(1, at: at(41))
        state.expire(at: at(70), sparing: 1)
        #expect(state.deadline == at(71))
        state.expire(at: at(71), sparing: 1)
        #expect(!state.isShown(1), "edited once, then idle for 30 s: hidden, not pushed again")
    }

    @Test("Edits count only while shown: an edit before a reveal, or of a hidden value, spares nothing")
    func editsOfHiddenValues() {
        var state = RevealState<Int>()
        state.edited(1, at: at(0))
        #expect(!state.isShown(1), "an edit never shows a value")
        state.toggle(1, mode: .temporary, at: at(1))
        state.edited(1, at: at(2))
        state.hide(1)
        state.toggle(1, mode: .temporary, at: at(10))
        state.expire(at: at(40), sparing: 1)
        #expect(!state.isShown(1), "the edit at 2 s belonged to an earlier reveal")
        state.toggle(1, mode: .temporary, at: at(50))
        state.edited(1, at: at(55))
        state.hideAll()
        state.toggle(1, mode: .temporary, at: at(60))
        state.expire(at: at(90), sparing: 1)
        #expect(!state.isShown(1), "hideAll forgets the edits too")
    }

    @Test("Sparing a value before its deadline changes nothing; hideAll hides a spared value too")
    func sparingOnlyAtDeadline() {
        var state = RevealState<Int>()
        state.toggle(1, mode: .temporary, at: at(0))
        state.edited(1, at: at(5))
        state.expire(at: at(10), sparing: 1)
        #expect(state.deadline == at(30))
        state.hideAll()
        #expect(!state.isShown(1))
    }

    @Test("The timer waits on the clock for the deadline, then gives the instant to expire at, which hides the value")
    func timerWaitsThenExpires() async {
        var state = RevealState<Int>()
        state.toggle(1, mode: .temporary, at: at(0))
        let clock = TestClock(now: at(1))
        let fired = await RevealState<Int>.waitForDeadline(state.deadline, clock: clock)
        #expect(clock.waits == [at(30)])
        #expect(fired == at(30))
        if let fired { state.expire(at: fired) }
        #expect(!state.isShown(1))
    }

    @Test("The timer never fires before the deadline, even on a clock that wakes early")
    func timerNeverEarly() async {
        let fired = await RevealState<Int>.waitForDeadline(at(30), clock: EarlyClock(now: at(29)))
        #expect(fired == at(30), "expires at the deadline itself at least")
    }

    @Test("No deadline: no wait, nothing to expire; a cancelled wait expires nothing")
    func timerIdleOrCancelled() async {
        let idle = TestClock(now: at(0))
        #expect(await RevealState<Int>.waitForDeadline(nil, clock: idle) == nil)
        #expect(idle.waits.isEmpty)
        let cancelled = TestClock(now: at(0), cancelled: true)
        #expect(await RevealState<Int>.waitForDeadline(at(30), clock: cancelled) == nil)
        #expect(cancelled.waits == [at(30)])
    }

    @Test("Temporary lasts 30 s; temporary is the default (owner decision entry.reveal_default)")
    func defaults() {
        #expect(RevealMode.temporaryDuration == .seconds(30))
        #expect(RevealMode.standard == .temporary)
        #expect(RevealMode.allCases == [.temporary, .toggle])
    }

    @Test("A stored mode is read back")
    func storedRoundTrip() {
        for mode in RevealMode.allCases {
            #expect(RevealMode(stored: mode.storedValue) == mode)
        }
        #expect(RevealMode.temporary.storedValue == "temporary")
        #expect(RevealMode.toggle.storedValue == "toggle")
    }

    @Test("Shown while typed: always for 30 s, then 30 s after the last edit while focused; the eye button's own reveal keeps its mode")
    func showWhileTyped() {
        var state = RevealState<Int>()
        state.showWhileTyped(1, at: at(0))
        #expect(state.isShown(1))
        #expect(state.deadline == at(30), "a bound even when the eye button's mode has none")
        state.edited(1, at: at(20))
        state.expire(at: at(30), sparing: 1)
        #expect(state.deadline == at(50))
        state.showWhileTyped(1, at: at(40))
        #expect(state.deadline == at(50), "already shown: nothing changes")
        state.expire(at: at(50), sparing: 1)
        #expect(!state.isShown(1))
        state.toggle(2, mode: .toggle, at: at(60))
        state.showWhileTyped(2, at: at(61))
        #expect(state.isShown(2))
        #expect(state.deadline == nil, "shown by the eye button until tapped again: the user's choice")
    }

    @Test("A missing, unknown or damaged stored mode reads as temporary (tolerant read)")
    func tolerantRead() {
        let values: [Any?] = [nil, "", "Toggle", " toggle", "always", "temporary30", 1, 0, true, 30.0, Data("toggle".utf8),
                              ["toggle"], ["mode": "toggle"]]
        for value in values {
            #expect(RevealMode(stored: value) == .temporary, "\(String(describing: value))")
        }
    }
}

/// A clock that never waits: it records each wait and either returns at once or behaves as cancelled.
private final class TestClock: Clock, @unchecked Sendable {
    typealias Instant = ContinuousClock.Instant
    var now: Instant
    var minimumResolution: Duration { .zero }
    var waits: [Instant] = []
    let cancelled: Bool

    init(now: Instant, cancelled: Bool = false) {
        self.now = now
        self.cancelled = cancelled
    }

    func sleep(until deadline: Instant, tolerance: Duration?) async throws {
        waits.append(deadline)
        if cancelled { throw CancellationError() }
        now = Swift.max(now, deadline)
    }
}

/// A clock that wakes before the deadline.
private final class EarlyClock: Clock, @unchecked Sendable {
    typealias Instant = ContinuousClock.Instant
    var now: Instant
    var minimumResolution: Duration { .zero }
    init(now: Instant) { self.now = now }
    func sleep(until deadline: Instant, tolerance: Duration?) async throws {}
}
