// SPDX-License-Identifier: MPL-2.0
import KDBXKit
import SwiftUI

/// How long a value shown in clear stays shown on a screen (#167), shared by the entry's detail and its editor: the
/// temporary reveal ends at its deadline; every value is hidden when the screen goes away or the scene leaves
/// `active`. The timer is the `.task(id:)` of the next deadline: hiding clears the deadline, which cancels the task
/// waiting for it. Source: SwiftUI `task(id:priority:_:)`, "If the id value changes, SwiftUI cancels and restarts the
/// task", "SwiftUI can automatically cancel the task after the view disappears" (read 2026-12-15); a task that does
/// outlive its view only hides values, never shows one. The wait itself is the engine's `waitForDeadline`, tested
/// with an injected clock. `spared` is the value being edited (the editor's focused field): never hidden under the
/// user's fingers (review round 1 of #216). Shared view (ADR 0008).
struct RevealLifetime<Key: Hashable & Sendable>: ViewModifier {
    @Binding var state: RevealState<Key>
    let spared: Key?

    @Environment(\.scenePhase) private var scenePhase

    struct TimerID: Equatable {
        let deadline: RevealState<Key>.Instant?
        let spared: Key?
    }

    func body(content: Content) -> some View {
        content
            // The spared value is part of the id: a change of focus restarts the wait with the current one, and a wait
            // that ends as the focus changes belongs to the cancelled task, which expires nothing (review round 2).
            .task(id: TimerID(deadline: state.deadline, spared: spared)) {
                if let instant = await RevealState<Key>.waitForDeadline(state.deadline, clock: ContinuousClock()) {
                    guard !Task.isCancelled else { return }
                    state.expire(at: instant, sparing: spared)
                }
            }
            .onDisappear { state.hideAll() }
            .onChange(of: scenePhase) { state.sceneChanged(to: scenePhase) }
    }
}

extension View {
    /// Hides the values of `state` on time (except `spared`, the value being edited), when the view goes away and
    /// when the app leaves the foreground.
    func revealLifetime<Key: Hashable & Sendable>(_ state: Binding<RevealState<Key>>, sparing spared: Key? = nil) -> some View {
        modifier(RevealLifetime(state: state, spared: spared))
    }
}

/// The eye button of a hidden value (#167), on the detail and in the editor: icon only, its VoiceOver label names the
/// field ("Show Password") and its value says whether the value is shown, so the state is heard, not only seen.
struct RevealButton: View {
    let shown: Bool
    /// The field's name, as the row shows it.
    let name: Text
    let action: () -> Void

    var body: some View {
        Button(shown ? "Hide" : "Show", systemImage: KadbixSymbol.revealAction(isShown: shown).name, action: action)
            .labelStyle(.iconOnly)
            // Bordered, not glass: glass is the one primary action's (docs/DESIGN.md rules, review of #138).
            .buttonStyle(.bordered)
            .accessibilityLabel(shown ? Text("Hide \(name)") : Text("Show \(name)"))
            .accessibilityValue(shown ? Text("Shown") : Text("Hidden"))
    }
}

/// The copy button on the right of a filled field (#167): the same copy as a tap on the value (docs/DECISIONS.md
/// `entry.tap_action`), local-only and expiring (`SecurePasteboard`); its VoiceOver label names the field
/// ("Copy User Name").
struct CopyButton: View {
    let name: Text
    let action: () -> Void

    var body: some View {
        Button("Copy", systemImage: KadbixSymbol.copy.name, action: action)
            .labelStyle(.iconOnly)
            .buttonStyle(.bordered)
            .accessibilityLabel(Text("Copy \(name)"))
    }
}
