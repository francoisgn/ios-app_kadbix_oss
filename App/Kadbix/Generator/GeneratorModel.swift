// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit
import Observation

/// The generator sheet (#97, docs/DECISIONS.md ui.generator): always shows a generated value, makes a new one on
/// every option change, and remembers the options in `UserDefaults`. It never stores a generated value (no history).
@MainActor
@Observable
final class GeneratorModel {
    enum Mode: String, CaseIterable, Sendable {
        case random
        case passphrase
    }

    var mode: Mode {
        didSet { optionsChanged() }
    }

    /// Random-mode options. A change that would leave no character group is refused (the previous options stay).
    var random: RandomPasswordOptions {
        didSet {
            if random.groups.isEmpty { random = oldValue } else { optionsChanged() }
        }
    }

    var passphrase: PassphraseOptions {
        didSet { optionsChanged() }
    }

    /// The value shown. Kept in memory only.
    private(set) var generated: GeneratedPassword

    /// The last preset tapped since this opening. Never stored: the remembered options come back without a mark.
    private var tapped: GeneratorPreset.Kind?

    private let defaults: UserDefaults
    /// The EFF list, read once (7 776 words); nil when it could not be read.
    @ObservationIgnored private var words: WordList?
    /// The list's longest word, measured once: the passphrase template's unit (#219).
    @ObservationIgnored private let longestWordLength: Int

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let stored = Self.load(from: defaults)
        let words = try? WordList.effLarge()
        let mode = words == nil ? .random : stored.mode
        self.words = words
        longestWordLength = words?.longestWordLength ?? 0
        self.mode = mode
        random = stored.random
        passphrase = stored.passphrase
        generated = Self.generate(mode: mode, random: stored.random, passphrase: stored.passphrase, words: words)
    }

    /// A new value with the current options.
    func regenerate() {
        generated = Self.generate(mode: mode, random: random, passphrase: passphrase, words: words)
    }

    private static func generate(
        mode: Mode, random: RandomPasswordOptions, passphrase: PassphraseOptions, words: WordList?
    ) -> GeneratedPassword {
        var generator = SystemRandomNumberGenerator()
        do {
            if mode == .passphrase, let words {
                return try PasswordGenerator.passphrase(passphrase, words: words, using: &generator)
            }
            return try PasswordGenerator.random(random, using: &generator)
        } catch {
            // Unreachable: `random` always keeps a group (didSet, load) and a read word list is never empty.
            preconditionFailure("generator options without a group or an empty word list")
        }
    }

    /// The longest output of the current mode, drawn hidden behind the value so that its area keeps one height per mode
    /// (#219, docs/DECISIONS.md generator.value_height): 128 characters, or 20 words with the chosen separator and digit,
    /// with the same break opportunities as `generated.display`.
    /// It changes with the mode (and a passphrase's separator or digit), never with the length, the word count or a
    /// new value.
    var reservedValue: String {
        switch mode {
        case .random: GeneratorLayout.withoutLineBreaks(GeneratorLayout.longestRandom)
        case .passphrase: GeneratorLayout.longestPassphrase(passphrase, longestWordLength: longestWordLength)
        }
    }

    /// Whether the passphrase mode can be offered (the word list was read).
    var hasWordList: Bool { words != nil }

    /// True when this group is the only one on: the UI disables its switch and says why.
    func isOnlyGroup(_ group: WritableKeyPath<RandomPasswordOptions, Bool>) -> Bool {
        random[keyPath: group] && random.groups.count == 1
    }

    /// The length where very strong (100 bits, ANSSI's highest level) starts, said under the slider.
    var veryStrongLength: Int? { random.shortestLength(for: .veryStrong) }

    /// What is said next to the length (#220, docs/DECISIONS.md generator.length_level): « 20 caractères · Très fort »,
    /// the length and the level the chosen groups give at that length, in the meter's words (`PasswordStrength.label`).
    /// `spoken` is VoiceOver's value, with a comma where the eye reads a middle dot (« 20 caractères, Très fort »).
    func lengthSummary(_ length: Int, spoken: Bool = false) -> String {
        Self.lengthSummary(length, random.strength(atLength: length), spoken: spoken)
    }

    /// The length row's room (#220, review round 1): the longest length with every level, in the current language,
    /// drawn hidden behind the row so that crossing a level never changes its line count (as #219 does for the value).
    var lengthSummaryTemplates: [String] {
        PasswordStrength.allCases.map { Self.lengthSummary(RandomPasswordOptions.lengthRange.upperBound, $0) }
    }

    private static func lengthSummary(_ length: Int, _ strength: PasswordStrength, spoken: Bool = false) -> String {
        let level = String(localized: strength.label)
        return spoken
            ? String(localized: "\(length.formatted()) characters, \(level)")
            : String(localized: "\(length.formatted()) characters · \(level)")
    }

    /// Switches a group; switching off the last one is refused.
    func setGroup(_ group: WritableKeyPath<RandomPasswordOptions, Bool>, _ isOn: Bool) {
        random[keyPath: group] = isOn
    }

    // MARK: Presets (#136)

    /// The presets the current mode offers: all of them for a password, those whose source gives a word count for a
    /// passphrase.
    var presets: [GeneratorPreset] {
        GeneratorPreset.all.filter { mode == .random || $0.passphrase != nil }
    }

    /// Sets the preset's options, password and passphrase, over the current ones; the mode stays the user's.
    func apply(_ preset: GeneratorPreset) {
        random = preset.random
        if let words = preset.passphrase { passphrase = words }
        tapped = preset.id
    }

    /// Whether the preset is marked as chosen: the last one tapped, while the current mode's options equal it. Options
    /// that equal a preset without a tap (the defaults equal ANSSI's) mark nothing: nobody chose it.
    func isMarked(_ preset: GeneratorPreset) -> Bool { tapped == preset.id && matches(preset) }

    private func matches(_ preset: GeneratorPreset) -> Bool {
        switch mode {
        case .random: random == preset.random
        case .passphrase: passphrase == preset.passphrase
        }
    }

    /// What VoiceOver reads on a preset's button: its source and what it sets.
    func spokenLabel(of preset: GeneratorPreset) -> String { "\(String(localized: preset.name)), \(detail(of: preset))" }

    /// What the preset sets in the current mode, « 21 caractères » or « 4 mots ».
    func detail(of preset: GeneratorPreset) -> String {
        if mode == .passphrase, let words = preset.passphrase {
            return String(localized: "\(words.wordCount.formatted()) words")
        }
        return String(localized: "\(preset.random.length.formatted()) characters")
    }

    private func optionsChanged() {
        save()
        regenerate()
    }

    // MARK: Stored options (never a generated value)

    /// Stored as soon as the generator has been used (`LaunchWindows.usedBefore`).
    nonisolated static let modeKey = "generator.mode"

    private enum Key {
        static let mode = GeneratorModel.modeKey
        static let length = "generator.random.length"
        static let uppercase = "generator.random.uppercase"
        static let lowercase = "generator.random.lowercase"
        static let digits = "generator.random.digits"
        static let symbols = "generator.random.symbols"
        static let excludeLookAlikes = "generator.random.excludeLookAlikes"
        static let wordCount = "generator.passphrase.wordCount"
        static let separator = "generator.passphrase.separator"
        static let capitalize = "generator.passphrase.capitalize"
        static let includeDigit = "generator.passphrase.includeDigit"
    }

    private func save() {
        defaults.set(mode.rawValue, forKey: Key.mode)
        defaults.set(random.length, forKey: Key.length)
        defaults.set(random.uppercase, forKey: Key.uppercase)
        defaults.set(random.lowercase, forKey: Key.lowercase)
        defaults.set(random.digits, forKey: Key.digits)
        defaults.set(random.symbols, forKey: Key.symbols)
        defaults.set(random.excludeLookAlikes, forKey: Key.excludeLookAlikes)
        defaults.set(passphrase.wordCount, forKey: Key.wordCount)
        defaults.set(passphrase.separator, forKey: Key.separator)
        defaults.set(passphrase.capitalize, forKey: Key.capitalize)
        defaults.set(passphrase.includeDigit, forKey: Key.includeDigit)
    }

    /// Tolerant read (CONVENTIONS.md persistence): a missing or wrongly typed value takes its default, and so does a
    /// word count out of range; options that would leave no group fall back to the standard ones.
    private struct Stored {
        var mode: Mode
        var random: RandomPasswordOptions
        var passphrase: PassphraseOptions
    }

    private static func load(from defaults: UserDefaults) -> Stored {
        func bool(_ key: String, _ fallback: Bool) -> Bool { defaults.object(forKey: key) as? Bool ?? fallback }
        func int(_ key: String, _ fallback: Int) -> Int { defaults.object(forKey: key) as? Int ?? fallback }
        let standard = RandomPasswordOptions.standard
        var random = RandomPasswordOptions(
            length: int(Key.length, standard.length), uppercase: bool(Key.uppercase, standard.uppercase),
            lowercase: bool(Key.lowercase, standard.lowercase), digits: bool(Key.digits, standard.digits),
            symbols: bool(Key.symbols, standard.symbols), excludeLookAlikes: bool(Key.excludeLookAlikes, standard.excludeLookAlikes))
        if random.groups.isEmpty { random = standard }
        random.length = random.clampedLength
        let base = PassphraseOptions()
        let storedWords = defaults.object(forKey: Key.wordCount) as? Int
        let passphrase = PassphraseOptions(
            wordCount: PassphraseOptions.wordCount(stored: storedWords),
            separator: defaults.string(forKey: Key.separator) ?? base.separator,
            capitalize: bool(Key.capitalize, base.capitalize), includeDigit: bool(Key.includeDigit, base.includeDigit))
        let mode = defaults.string(forKey: Key.mode).flatMap(Mode.init(rawValue:)) ?? .random
        return Stored(mode: mode, random: random, passphrase: passphrase)
    }
}

/// One sheet per model (`.sheet(item:)`): a new model, so a new value, each time the sheet opens.
extension GeneratorModel: Identifiable {}
