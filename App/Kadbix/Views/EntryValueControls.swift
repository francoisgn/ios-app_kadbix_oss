// SPDX-License-Identifier: MPL-2.0
import KDBXKit
import SwiftUI

/// How long a value shown in clear stays shown on a screen (#167), shared by the entry's detail and its editor: the
/// temporary reveal ends at its deadline; every value is hidden when the screen goes away or the scene leaves
/// `active`. The timer is the `.task(id:)` of the next deadline: hiding clears the deadline, which cancels the task
/// waiting for it. Source: SwiftUI `task(id:priority:_:)`, "If the id value changes, SwiftUI cancels and restarts the
/// task", "SwiftUI can automatically cancel the task after the view disappears" (read 2026-12-15); a task that does
/// outlive its view only hides values, never shows one. Shared view (ADR 0008).
struct RevealLifetime<Key: Hashable & Sendable>: ViewModifier {
    @Binding var state: RevealState<Key>

    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .task(id: state.deadline) {
                guard let deadline = state.deadline else { return }
                do {
                    try await Task.sleep(until: deadline, clock: .continuous)
                } catch {
                    return  // Cancelled: the value was hidden, or another deadline replaced this one.
                }
                // The deadline itself at least: the wait never ends without hiding what it waited for.
                state.expire(at: max(ContinuousClock.now, deadline))
            }
            .onDisappear { state.hideAll() }
            .onChange(of: scenePhase) { state.sceneChanged(to: scenePhase) }
    }
}

extension View {
    /// Hides the values of `state` on time, when the view goes away and when the app leaves the foreground.
    func revealLifetime<Key: Hashable & Sendable>(_ state: Binding<RevealState<Key>>) -> some View {
        modifier(RevealLifetime(state: state))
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
