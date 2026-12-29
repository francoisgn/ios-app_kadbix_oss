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

/// A row's name above its value, with "Copied" after a copy at the end of the line. Its room is kept before the copy, so
/// the row never changes height and the rows below never move. At the largest text sizes there is no such room, and the
/// check of the copy button (`CopyButton`) says it instead; VoiceOver hears "Copied" at every size.
struct FieldCaption: View {
    let name: Text
    let isCopied: Bool

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let isLargest = dynamicTypeSize.isAccessibilitySize
        HStack {
            name
                // Over the name, so that it takes no room.
                .overlay {
                    if isLargest && isCopied { Color.clear.accessibilityElement().accessibilityLabel(Text("Copied")) }
                }
            if !isLargest {
                Spacer()
                mark.hidden().overlay { if isCopied { mark } }
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    /// Not a `Label`: a list row starts its separator at a label's title, even one that is hidden.
    private var mark: some View {
        HStack(spacing: 4) {
            Image(systemName: KadbixSymbol.copied.name).accessibilityHidden(true)
            Text("Copied")
        }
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
            .buttonStyle(CardIconButtonStyle())
            .accessibilityLabel(shown ? Text("Hide \(name)") : Text("Show \(name)"))
            .accessibilityValue(shown ? Text("Shown") : Text("Hidden"))
    }
}

/// The copy button on the right of a filled field (#167): the same copy as a tap on the value (docs/DECISIONS.md
/// `entry.tap_action`), local-only and expiring (`SecurePasteboard`); its VoiceOver label names the field
/// ("Copy User Name").
struct CopyButton: View {
    let name: Text
    let isCopied: Bool
    let action: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        // Where the caption has no room for "Copied": the check in the place and the room of the copy symbol.
        let marksCopy = isCopied && dynamicTypeSize.isAccessibilitySize
        Button(action: action) {
            Label {
                Text("Copy")
            } icon: {
                Image(systemName: KadbixSymbol.copy.name)
                    .opacity(marksCopy ? 0 : 1)
                    .overlay { if marksCopy { Image(systemName: KadbixSymbol.copied.name) } }
            }
        }
            .buttonStyle(CardIconButtonStyle())
            .accessibilityLabel(Text("Copy \(name)"))
    }
}

/// The look of the icon buttons on a field's card, the copy and eye buttons (#228, owner feedback F34): the symbol in
/// the label colour, with no capsule, on a hit area of at least 44 × 44 pt (HIG Buttons, "a hit region of at least
/// 44x44 pt"). Not `.bordered` nor `.borderless`: both draw the app tint, the brand yellow, which is never a glyph on
/// a light background (docs/DECISIONS.md `brand.colors`); on the light grey card of filled fields it read at 1.4:1.
/// Not glass either: glass is the one primary action's (docs/DESIGN.md rules, review of #138). A custom style, so a
/// list row with several buttons still sends each tap to its own button.
struct CardIconButtonStyle: ButtonStyle {
    /// The label colour (`UIColor.label`: black in light, white in dark, kept by Increase Contrast): 16.7:1 on the
    /// filled card in light (white 0.90) and 12.6:1 in dark (white 0.20), `EntryButtonContrastTests`. The secondary
    /// label colour would read about 3.1:1 in light, under the 4.5:1 the project asks (#228).
    static let glyph: Color = .primary

    func makeBody(configuration: Configuration) -> some View {
        CardIcon(configuration: configuration)
    }

    /// A view, so it can read whether the button is enabled: a custom style with its own colour is not dimmed by the
    /// system when the button is disabled (review round 1 of #231).
    private struct CardIcon: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .labelStyle(.iconOnly)
                .foregroundStyle(CardIconButtonStyle.glyph)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
                // Pressed: a dimmed symbol, as a plain system button does (about 2.8:1 light, 3.4:1 dark, for the
                // press only); disabled: dimmed further, as inactive controls are (WCAG 2.2 SC 1.4.11 exempts them).
                .opacity(configuration.isPressed ? 0.4 : isEnabled ? 1 : 0.3)
        }
    }
}
