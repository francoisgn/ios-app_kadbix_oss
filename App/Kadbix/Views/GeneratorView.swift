// SPDX-License-Identifier: MPL-2.0
import KDBXKit
import SwiftUI

/// The password generator (#97, docs/DECISIONS.md ui.generator): standalone from My Vaults ("Copy"), and later from
/// the entry editor ("Use", LOT-040 #39). Shared view (ADR 0008): no iOS-only API outside `#if os(iOS)`.
struct GeneratorView: View {
    enum Purpose {
        /// Standalone: the value goes to the pasteboard.
        case copy
        /// From the entry editor: the value fills the password field.
        case use((String) -> Void)
    }

    @Bindable var model: GeneratorModel
    let purpose: Purpose

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var copied = false
    /// The value area's natural height, measured to cap it (#219); nil until the first measure, so that the first
    /// layout is the natural one, never a collapsed area (review round 2).
    @State private var valueHeight: CGFloat?

    var body: some View {
        NavigationStack {
            Form {
                // The kind of secret first, right under the title (owner feedback F11, #133).
                Section {
                    Picker("Type", selection: $model.mode) {
                        Text("Password").tag(GeneratorModel.Mode.random)
                        if model.hasWordList { Text("Passphrase").tag(GeneratorModel.Mode.passphrase) }
                    }
                    .pickerStyle(.segmented)
                }
                valueSection
                switch model.mode {
                case .random: randomOptions
                case .passphrase: passphraseOptions
                }
            }
            .navigationTitle("Generator")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    // A cross, read "Close" by VoiceOver (owner feedback F12, #134).
                    Button("Close", systemImage: KadbixSymbol.close.name) { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) { useAction }
            .onChange(of: model.generated.value) { copied = false }
        }
    }

    private var valueSection: some View {
        Section {
            valueArea
            StrengthMeter(generated: model.generated)
            // Regenerate on the left, Copy on the right, both drawn as (bordered) buttons (owner feedback F10, #132), each in
            // the primary text colour: the yellow tint is never text on a light background (brand.colors, #228).
            // Side by side when they fit; stacked and centred at the largest text sizes, a label wrapping rather than
            // being cut (review of #138).
            ViewThatFits(in: .horizontal) {
                HStack {
                    regenerateButton.fixedSize()
                    Spacer()
                    copyButton.fixedSize()
                }
                VStack(spacing: 8) {
                    regenerateButton.frame(maxWidth: .infinity)
                    copyButton.frame(maxWidth: .infinity)
                }
            }
            if copied {
                Text("Only on this device. Cleared from the clipboard in \(SecurePasteboard.lifetimeText()).")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    /// The value's font, shared with its template and with the hosted layout test (#219).
    static let valueFont = Font.system(.title3, design: .monospaced)

    /// The value at the top of the room its mode's longest output takes (#219, owner decision « Max par mode »), so
    /// that no length, word count or Regenerate moves what lies below. At large text sizes that room can be taller than
    /// the screen (20 one-word lines, 128 characters at AX5): the area is capped at half the visible height. The row's
    /// height comes from the template; whether it scrolls comes from the visible value alone, so a short value under a
    /// tall template is not a scroll view (CodeRabbit on #224).
    @ViewBuilder private var valueArea: some View {
        if let natural = valueHeight {
            Self.fitOrScroll(visibleValue)
                .containerRelativeFrame(.vertical, alignment: .topLeading) { length, _ in min(length / 2, natural) }
                // The template, measured behind the value: a mode, separator or digit change resizes the room.
                .background(alignment: .topLeading) { measured(Self.reserving(model.reservedValue) { EmptyView() }) }
        } else {
            // First layout: no cap before the first measure, so the area never opens collapsed (review round 2).
            measured(Self.reserving(model.reservedValue) { visibleValue })
        }
    }

    /// The template's room, at its natural height (never squeezed), reported as `valueHeight`.
    private func measured(_ room: some View) -> some View {
        room
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { valueHeight = $0 }
    }

    /// `value` itself when it fits the height it is given, so that no inner scroll view takes the form's drags; a
    /// scroll view only when it is taller. Chosen by layout, not by state. Static so that `GeneratorValueLayoutTests`
    /// checks the choice.
    static func fitOrScroll<Value: View>(_ value: Value) -> some View {
        ViewThatFits(in: .vertical) {
            value
            ScrollView { value }
                .scrollBounceBehavior(.basedOnSize)
        }
    }

    /// The value as drawn: in the value's font, at its natural height (never truncated), full width.
    static func valueText<Content: View>(_ content: Content) -> some View {
        content
            .font(valueFont)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var visibleValue: some View {
        // Hidden as soon as the app is not active: the app switcher's snapshot never shows it (AGENTS.md §3.8).
        // Drawn with word joiners (`display`), read and copied without them (`value`).
        Self.valueText(
            Text(verbatim: Self.shown(model.generated.display, phase: scenePhase))
                .privacySensitive()
                .speechSpellsOutCharacters(model.mode == .random)
                .accessibilityLabel(Text("Generated password"))
                .accessibilityValue(Text(verbatim: Self.shown(model.generated.value, phase: scenePhase))))
    }

    /// `value` at the top of the room `template` takes, both in the value's font: the area is as tall as the taller of
    /// the two, the template (#219). Static so that `GeneratorValueLayoutTests` measures this very layout.
    static func reserving<Value: View>(_ template: String, @ViewBuilder value: () -> Value) -> some View {
        ZStack(alignment: .topLeading) {
            // The template: laid out like the value, never seen nor read.
            Text(verbatim: template)
                .hidden()
                .accessibilityHidden(true)
            value()
        }
        .font(valueFont)
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    @ViewBuilder private var randomOptions: some View {
        Section {
            // The length and the level it gives, « 20 caractères · Très fort » (#220, owner decision « Niveau courant
            // seul »): the level stays in view while the slider moves, even when the meter has scrolled away. The
            // Stepper's own label, so that it wraps at large text sizes rather than squeezing the buttons.
            // Every level's text at 128 characters, hidden behind it: the row keeps the height of the longest one, so
            // crossing a level while dragging never moves the slider under the finger (review round 1).
            Stepper(value: $model.random.length, in: RandomPasswordOptions.lengthRange) {
                ZStack(alignment: .topLeading) {
                    ForEach(model.lengthSummaryTemplates, id: \.self) { template in
                        Text(verbatim: template).hidden().accessibilityHidden(true)
                    }
                    Text(verbatim: model.lengthSummary(model.random.length))
                }
                .monospacedDigit()
            }
            .accessibilityLabel(Text("Length"))
            .accessibilityValue(Text(verbatim: model.lengthSummary(model.random.length, spoken: true)))
            LengthSlider(
                length: $model.random.length, range: RandomPasswordOptions.lengthRange
            ) { model.lengthSummary($0, spoken: true) }
        } footer: {
            if let length = model.veryStrongLength?.formatted() {
                Text("Levels at ANSSI 🇫🇷's 65, 85 and 100 bits. Very strong from \(length) characters; beyond, the gain is marginal.")
            }
        }
        Section {
            groupToggle("Upper Case (A–Z)", \.uppercase)
            groupToggle("Lower Case (a–z)", \.lowercase)
            groupToggle("Digits (0–9)", \.digits)
            groupToggle("Symbols (!@#…)", \.symbols)
            optionToggle("Exclude Look-Alikes (0 O o 1 l I |)", isOn: $model.random.excludeLookAlikes)
        } footer: {
            Text("At least one character of each chosen group. One group always stays on.")
        }
    }

    private func groupToggle(_ title: LocalizedStringKey, _ group: WritableKeyPath<RandomPasswordOptions, Bool>) -> some View {
        optionToggle(title, isOn: Binding(get: { model.random[keyPath: group] }, set: { model.setGroup(group, $0) }))
            .disabled(model.isOnlyGroup(group))
    }

    /// Every switch of the screen: the controls' tint, not the switches' default green, a strength colour (#221).
    private func optionToggle(_ title: LocalizedStringKey, isOn: Binding<Bool>) -> some View {
        Toggle(title, isOn: isOn).kadbixControlTint()
    }

    @ViewBuilder private var passphraseOptions: some View {
        Section {
            LabeledContent("Words") {
                Stepper(value: $model.passphrase.wordCount, in: PassphraseOptions.wordCountRange) {
                    Text(model.passphrase.wordCount, format: .number).monospacedDigit()
                }
                .fixedSize()
            }
            Picker("Separator", selection: $model.passphrase.separator) {
                Text("Hyphen (-)").tag("-")
                Text("Space").tag(" ")
                Text("Period (.)").tag(".")
                Text("Underscore (_)").tag("_")
                Text("None").tag("")
            }
            optionToggle("Capitalize Words", isOn: $model.passphrase.capitalize)
            optionToggle("Add a Digit", isOn: $model.passphrase.includeDigit)
        } footer: {
            Text("Words from the EFF large word list (eff.org, CC BY 4.0).")
        }
    }

    private var regenerateButton: some View {
        Button("Regenerate", systemImage: KadbixSymbol.regenerate.name, action: model.regenerate)
            // Bordered, not glass: glass is the one primary action's (docs/DESIGN.md rules, review of #138).
            .buttonStyle(.bordered)
            .foregroundStyle(.primary)
            .labelStyle(.titleAndIcon)
    }

    private var copyButton: some View {
        Button(copied ? "Copied" : "Copy", systemImage: KadbixSymbol.generatorAction(copies: true, done: copied).name) {
            copied = SecurePasteboard.copy(model.generated.value)
        }
        // Bordered, not glass: glass is the one primary action's (docs/DESIGN.md rules, review of #138).
        .buttonStyle(.bordered)
        .foregroundStyle(.primary)
        .labelStyle(.titleAndIcon)
    }

    /// The value, or a mask while the app is inactive or in the background.
    static func shown(_ value: String, phase: ScenePhase) -> String {
        phase == .active ? value : String(repeating: "•", count: 12)
    }

    /// The one primary action, from the entry editor only: "Use Password" fills the field. Standalone, the Copy
    /// button of the value's row is the action.
    @ViewBuilder private var useAction: some View {
        if case .use(let use) = purpose {
            Button {
                use(model.generated.value)
                dismiss()
            } label: {
                Label {
                    Text("Use Password")
                } icon: {
                    Image(systemName: KadbixSymbol.generatorAction(copies: false, done: false).name)
                }
            }
            .kadbixPrimaryAction()
            .padding()
            .frame(maxWidth: .infinity)
        }
    }
}

/// Strength in words and a bar: the label carries it, colour never alone.
struct StrengthMeter: View {
    let generated: GeneratedPassword

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ProgressView(value: min(generated.entropyBits, 128), total: 128)
                .tint(generated.strength.color)
                .accessibilityHidden(true)
            HStack {
                Text(generated.strength.label).font(.subheadline.weight(.semibold))
                Spacer()
                Text("\(generated.entropyBits, format: .number.precision(.fractionLength(0))) bits")
                    .font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
            }
        }
        .accessibilityElement(children: .combine)
    }
}

extension PasswordStrength {
    /// What the user is told (thresholds in KDBXKit, from ANSSI: under 65, 85, 100 bits): under the meter's bar and
    /// next to the length (#220). A resource, so that it is also read as a `String` (the slider's VoiceOver value).
    var label: LocalizedStringResource {
        switch self {
        case .weak: "Weak"
        case .fair: "Fair"
        case .strong: "Strong"
        case .veryStrong: "Very Strong"
        }
    }

    var color: Color {
        switch self {
        case .weak: .red
        case .fair: .orange
        case .strong: .green
        case .veryStrong: .green
        }
    }
}
