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

    var body: some View {
        NavigationStack {
            Form {
                valueSection
                Section {
                    Picker("Type", selection: $model.mode) {
                        Text("Password").tag(GeneratorModel.Mode.random)
                        if model.hasWordList { Text("Passphrase").tag(GeneratorModel.Mode.passphrase) }
                    }
                    .pickerStyle(.segmented)
                }
                switch model.mode {
                case .random: randomOptions
                case .passphrase: passphraseOptions
                }
            }
            .navigationTitle("Generator")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) { actions }
            .onChange(of: model.generated.value) { copied = false }
        }
    }

    private var valueSection: some View {
        Section {
            // Hidden as soon as the app is not active: the app switcher's snapshot never shows it (AGENTS.md §3.8).
            Text(verbatim: Self.shown(model.generated.value, phase: scenePhase))
                .privacySensitive()
                .font(.system(.title3, design: .monospaced))
                .frame(maxWidth: .infinity, alignment: .leading)
                .speechSpellsOutCharacters(model.mode == .random)
                .accessibilityLabel(Text("Generated password"))
                .accessibilityValue(Text(verbatim: Self.shown(model.generated.value, phase: scenePhase)))
            StrengthMeter(generated: model.generated)
            // Plain text colour: the yellow tint is never text on a light background (brand.colors).
            Button("Regenerate", systemImage: KadbixSymbol.regenerate.name, action: model.regenerate)
                .foregroundStyle(.primary)
        }
    }

    @ViewBuilder private var randomOptions: some View {
        Section {
            LabeledContent("Length") {
                Stepper(value: $model.random.length, in: RandomPasswordOptions.lengthRange) {
                    Text(model.random.length, format: .number).monospacedDigit()
                }
                .fixedSize()
            }
            Slider(
                value: Binding(get: { Double(model.random.length) }, set: { model.random.length = Int($0.rounded()) }),
                in: Double(RandomPasswordOptions.lengthRange.lowerBound)...Double(RandomPasswordOptions.lengthRange.upperBound), step: 1
            ) { Text("Length") }
        }
        Section {
            groupToggle("Upper Case (A–Z)", \.uppercase)
            groupToggle("Lower Case (a–z)", \.lowercase)
            groupToggle("Digits (0–9)", \.digits)
            groupToggle("Symbols (!@#…)", \.symbols)
            Toggle("Exclude Look-Alikes (0 O o 1 l I |)", isOn: $model.random.excludeLookAlikes)
        } footer: {
            Text("At least one character of each chosen group. One group always stays on.")
        }
    }

    private func groupToggle(_ title: LocalizedStringKey, _ group: WritableKeyPath<RandomPasswordOptions, Bool>) -> some View {
        Toggle(title, isOn: Binding(get: { model.random[keyPath: group] }, set: { model.setGroup(group, $0) }))
            .disabled(model.isOnlyGroup(group))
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
            Toggle("Capitalize Words", isOn: $model.passphrase.capitalize)
            Toggle("Add a Digit", isOn: $model.passphrase.includeDigit)
        } footer: {
            Text("Words from the EFF large word list (eff.org, CC BY 4.0).")
        }
    }

    /// The one primary action: "Copy" standalone, "Use Password" from the entry editor.
    private var actions: some View {
        VStack(spacing: 6) {
            Button(action: primary) {
                Label {
                    Text(primaryTitle)
                } icon: {
                    Image(systemName: KadbixSymbol.generatorAction(copies: isCopy, done: copied).name)
                }
            }
            .kadbixPrimaryAction()
            if copied {
                Text("Only on this device. Cleared from the clipboard in \(SecurePasteboard.lifetimeText).")
                    .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
        }
        .padding()
        .frame(maxWidth: .infinity)
    }

    private var primaryTitle: LocalizedStringKey {
        switch purpose {
        case .copy: copied ? "Copied" : "Copy"
        case .use: "Use Password"
        }
    }

    /// The value, or a mask while the app is inactive or in the background.
    static func shown(_ value: String, phase: ScenePhase) -> String {
        phase == .active ? value : String(repeating: "•", count: 12)
    }

    private var isCopy: Bool {
        if case .copy = purpose { true } else { false }
    }

    private func primary() {
        switch purpose {
        case .copy:
            copied = SecurePasteboard.copy(model.generated.value)
        case .use(let use):
            use(model.generated.value)
            dismiss()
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
    /// What the user is told (thresholds in KDBXKit: under 40, 60, 80 bits).
    var label: LocalizedStringKey {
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
