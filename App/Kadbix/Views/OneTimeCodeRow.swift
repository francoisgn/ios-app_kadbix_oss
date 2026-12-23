// SPDX-License-Identifier: MPL-2.0
import KDBXKit
import SwiftUI

/// The one-time code of an entry (LOT-025 part 2, #34): the digits in two groups, the seconds left as a number and a
/// ring, or why there is no code. A tap copies the code, as on every row (docs/DECISIONS.md `entry.tap_action`).
///
/// The code is not masked: the rule masks the password and the values the file protects, and this is neither. It is
/// computed, it expires within its period, and it does not give the seed. It still hides, like
/// every shown value, as soon as the app is not active, and goes with the entry on lock.
///
/// `TimelineView` redraws on whole seconds of the clock, where RFC 6238's periods start (T0 = 0), so the code changes at
/// the period itself. Nothing is animated: the ring steps with the number, so Reduce Motion has nothing to remove.
/// Shared view (ADR 0008).
struct OneTimeCodeRow: View {
    let code: OneTimeCode
    /// The step whose code was copied last: "Copied" shows while that code is still the one on screen.
    let copiedStep: UInt64?
    let copy: () -> Void

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// The ring grows with the text next to it.
    @ScaledMetric(relativeTo: .body) private var ringSize = 18.0

    private static let name = LocalizedStringKey("One-Time Code")

    var body: some View {
        if Self.shows(in: scenePhase) {
            // Made again on each return to the app: its first date is then the present one, never the date it left at.
            TimelineView(.periodic(from: Date(timeIntervalSince1970: 0), by: 1)) { context in
                switch code.display(at: context.date) {
                case .code(let current): codeRow(current)
                case .counterBased:
                    noCode("No code: it depends on a counter (HOTP), and Kadbix cannot make the next one yet.")
                case .unavailable(let error): noCode(Self.message(error), warning: true)
                }
            }
            // Outside the timeline, so an open menu is not made again each second; the date only says whether there is a
            // code to copy, the copy reads its own.
            .contextMenu {
                if case .code = code.display(at: .now) {
                    Button("Copy", systemImage: KadbixSymbol.copy.name, action: copy)
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 4) {
                caption
                Text(verbatim: "••••••").font(.title3.monospaced()).accessibilityLabel(Text("Hidden"))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var caption: some View {
        Text(Self.name).font(.caption).foregroundStyle(.secondary)
    }

    private func codeRow(_ current: OneTimeCode.Current) -> some View {
        HStack(spacing: 8) {
            Button(action: copy) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        caption
                        Spacer()
                        if copiedStep == current.step {
                            Label("Copied", systemImage: KadbixSymbol.copied.name)
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    // Side by side, or one above the other at the largest text sizes, where a line is too short for both.
                    let layout = dynamicTypeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 12))
                    layout {
                        // Never cut: a code too wide for the line breaks between its two groups.
                        Text(verbatim: current.grouped)
                            .font(.title3.monospaced())
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityLabel(Text(verbatim: current.spoken))
                        timeLeft(current)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            // Plain text colour: the yellow tint is never text on a light background (brand.colors).
            .foregroundStyle(.primary)
            .accessibilityHint(Text("Copies the value"))
            // The label holds the digits and the seconds: Voice Control needs a name that stays the same.
            .accessibilityInputLabels([Text(Self.name)])
            .accessibilityAddTraits(.updatesFrequently)
            CopyButton(name: Text(Self.name), action: copy)
        }
    }

    /// The seconds left, written next to the ring: neither the shape nor a colour carries them alone.
    private func timeLeft(_ current: OneTimeCode.Current) -> some View {
        HStack(spacing: 6) {
            // Inset by half the line, so the ring lines up with the digits above it at the largest text sizes.
            Circle().inset(by: ringSize / 12)
                .stroke(.primary.opacity(0.2), lineWidth: ringSize / 6)
                .overlay {
                    Circle().inset(by: ringSize / 12).trim(from: 0, to: current.fractionRemaining)
                        .stroke(.primary, lineWidth: ringSize / 6)
                        .rotationEffect(.degrees(-90))
                }
                .frame(width: ringSize, height: ringSize)
                .accessibilityHidden(true)
            Text(verbatim: Self.timeLeft(current.secondsRemaining, width: .narrow))
                .font(.callout.monospacedDigit())
                .accessibilityLabel(Text("\(Self.timeLeft(current.secondsRemaining, width: .wide)) left"))
        }
    }

    /// No code to copy: no tap, no copy button, no hint that promises one.
    private func noCode(_ message: LocalizedStringResource, warning: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            caption
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if warning { Image(systemName: KadbixSymbol.warning.name).accessibilityHidden(true) }
                Text(message)
            }
            .font(.callout)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    /// Hidden in the app switcher and in the background, as every shown value (`RevealState.sceneChanged`).
    static func shows(in phase: ScenePhase) -> Bool { phase == .active }

    /// Why there is no code: what is wrong, never the value that is.
    static func message(_ error: OTPError) -> LocalizedStringResource {
        switch error {
        case .missingSecret: "No code: the secret key is missing."
        case .ambiguousSecret: "No code: this entry holds several different secret keys or settings."
        case .invalidSecret: "No code: the secret key is not valid."
        case .invalidDigits: "No code: its length must be 6 to 8 digits."
        case .invalidPeriod: "No code: its period is not a valid number of seconds."
        case .invalidCounter: "No code: its counter is not a valid number."
        case .unsupportedAlgorithm: "No code: Kadbix does not support its algorithm."
        case .unsupportedFormat: "No code: Kadbix does not support its format."
        case .invalidTime: "No code: the date of this device is not valid."
        }
    }

    /// "12s" on screen, "12 seconds" for VoiceOver, in the user's language by default.
    static func timeLeft(
        _ seconds: Int, width: Duration.UnitsFormatStyle.UnitWidth, locale: Locale = .autoupdatingCurrent
    ) -> String {
        Duration.seconds(seconds).formatted(.units(allowed: [.minutes, .seconds], width: width).locale(locale))
    }

    /// Copies the code valid at `now`, the moment of the tap, not the one last drawn, and gives its step; nil when there
    /// is none or the pasteboard refuses. `pasteboard` is a test double's seam, as in `EntryDetailView.copy`.
    @MainActor
    static func copy(
        _ code: OneTimeCode, now: Date = .now, defaults: UserDefaults = .standard,
        pasteboard: @MainActor (String, Date, UserDefaults) -> Bool = { SecurePasteboard.copy($0, now: $1, defaults: $2) }
    ) -> UInt64? {
        guard case .code(let current) = code.display(at: now), pasteboard(current.digits, now, defaults) else { return nil }
        return current.step
    }
}
