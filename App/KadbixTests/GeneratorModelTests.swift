// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit
import SwiftUI
import Testing
@testable import Kadbix

/// The generator sheet's model (#97): it always shows a value, regenerates on every option change, remembers the
/// options (never a generated value), and never lets the last character group be switched off.
@MainActor
@Suite("Generator model")
struct GeneratorModelTests {
    static func defaults() throws -> UserDefaults {
        let name = "generator-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @Test("Opens with a value of the standard options; regenerating gives another one")
    func opensWithValue() throws {
        let model = GeneratorModel(defaults: try Self.defaults())
        #expect(model.mode == .random)
        #expect(model.generated.value.count == RandomPasswordOptions.standard.length)
        let first = model.generated.value
        model.regenerate()
        #expect(model.generated.value != first)
    }

    @Test("Changing an option regenerates and is remembered; the generated value is never stored")
    func optionsRemembered() throws {
        let defaults = try Self.defaults()
        let model = GeneratorModel(defaults: defaults)
        model.random.length = 32
        model.random.symbols = false
        #expect(model.generated.value.count == 32)
        #expect(!model.generated.value.contains { RandomPasswordOptions.symbols.contains($0) })
        model.mode = .passphrase
        model.passphrase.wordCount = 9
        let value = model.generated.value
        let again = GeneratorModel(defaults: defaults)
        #expect(again.mode == .passphrase)
        #expect(again.passphrase.wordCount == 9)
        #expect(again.random.length == 32)
        #expect(again.random.symbols == false)
        let stored = defaults.dictionaryRepresentation().values.map { "\($0)" }.joined()
        #expect(!stored.contains(value), "no generated value in the stored options")
    }

    @Test("A first opening makes 21 characters; a remembered 20, the default until then, stays 20 (#136)")
    func defaultLength() throws {
        #expect(GeneratorModel(defaults: try Self.defaults()).generated.value.count == 21)
        // What the version before stored as soon as any option changed: its default length with the rest.
        let defaults = try Self.defaults()
        defaults.set("random", forKey: "generator.mode")
        defaults.set(20, forKey: "generator.random.length")
        for group in ["uppercase", "lowercase", "digits"] { defaults.set(true, forKey: "generator.random.\(group)") }
        defaults.set(false, forKey: "generator.random.symbols")
        let model = GeneratorModel(defaults: defaults)
        #expect(model.random == RandomPasswordOptions(length: 20, uppercase: true, lowercase: true, digits: true))
        #expect(model.generated.value.count == 20)
        #expect(defaults.integer(forKey: "generator.random.length") == 20)
    }

    @Test("A first opening makes 8 words, Very Strong; a remembered 6, the default until then, stays 6 (#170)")
    func defaultWordCount() throws {
        let fresh = GeneratorModel(defaults: try Self.defaults())
        fresh.mode = .passphrase
        #expect(fresh.passphrase.wordCount == 8)
        #expect(PasswordStrength(entropyBits: fresh.generated.entropyBits) == .veryStrong)
        // What the version before stored as soon as any option changed: its default word count with the rest.
        let defaults = try Self.defaults()
        defaults.set("passphrase", forKey: "generator.mode")
        defaults.set(6, forKey: "generator.passphrase.wordCount")
        let model = GeneratorModel(defaults: defaults)
        #expect(model.passphrase.wordCount == 6)
        #expect(PasswordStrength(entropyBits: model.generated.entropyBits) == .fair)
        // Another option changes: everything is stored again, the word count still 6.
        model.passphrase.capitalize = true
        #expect(defaults.integer(forKey: "generator.passphrase.wordCount") == 6)
    }

    @Test("A stored word count outside 3…20 opens at the default (#170)", arguments: [0, 50])
    func storedWordCountOutOfRange(stored: Int) throws {
        let defaults = try Self.defaults()
        defaults.set(stored, forKey: "generator.passphrase.wordCount")
        #expect(GeneratorModel(defaults: defaults).passphrase.wordCount == 8)
    }

    @Test("No flag in the generator, in any language (docs/DECISIONS.md generator.no_flag)")
    func noFlag() throws {
        func hasFlag(_ text: String) -> Bool { text.unicodeScalars.contains { (0x1F1E6...0x1F1FF).contains($0.value) } }
        #expect(hasFlag("🇫🇷"))
        for file in ["Kadbix/Views/GeneratorView.swift", "Kadbix/Views/GeneratorPresetsSection.swift",
                     "Kadbix/Views/RecommendationsView.swift", "Kadbix/Localizable.xcstrings"] {
            #expect(!hasFlag(try GeneratorDesignTests.source(file)), "\(file)")
        }
    }

    @Test("The last character group cannot be switched off")
    func lastGroupStays() throws {
        let model = GeneratorModel(defaults: try Self.defaults())
        model.random.uppercase = false
        model.random.digits = false
        model.random.symbols = false
        #expect(model.isOnlyGroup(\.lowercase))
        model.setGroup(\.lowercase, false)
        #expect(model.random.lowercase, "refused: it is the last one")
        #expect(!model.generated.value.isEmpty)
    }

    @Test("The value is masked whenever the app is not active (app switcher snapshot)")
    func maskedWhenInactive() {
        let value = "Secret-123"
        #expect(GeneratorView.shown(value, phase: .active) == value)
        // 12 bullets whatever the value: the hosted layout tests set the phase to active to measure the value (#229).
        let mask = String(repeating: "•", count: 12)
        #expect(GeneratorView.shown(value, phase: .inactive) == mask)
        #expect(GeneratorView.shown(value, phase: .background) == mask)
        #expect(GeneratorView.shown(String(repeating: "w", count: 128), phase: .inactive) == mask)
    }

    @Test("Strength follows the options: 4 lower-case letters are weak, 21 characters of every group very strong")
    func strength() throws {
        let model = GeneratorModel(defaults: try Self.defaults())
        #expect(model.generated.strength == .veryStrong)
        model.random = RandomPasswordOptions(length: 4, lowercase: true)
        #expect(model.generated.strength == .weak)
    }

    @Test("The very strong length of the footer follows the chosen groups (ANSSI, #135)")
    func veryStrongLength() throws {
        let model = GeneratorModel(defaults: try Self.defaults())
        #expect(model.veryStrongLength == 16)
        model.random = RandomPasswordOptions(length: 20, lowercase: true)
        #expect(model.veryStrongLength == 22)
    }

    @Test("Next to the length, the level the chosen groups give at that length, in the meter's words (#220)")
    func lengthSummary() throws {
        let model = GeneratorModel(defaults: try Self.defaults())
        func name(_ strength: PasswordStrength) -> String { String(localized: strength.label) }
        // « 20 caractères · Très fort »: the length, a middle dot, the level; VoiceOver hears a comma instead.
        func shown(_ length: Int, _ level: PasswordStrength) -> String {
            String(localized: "\(length.formatted()) characters · \(name(level))")
        }
        #expect(model.lengthSummary(20) == shown(20, .veryStrong))
        #expect(model.lengthSummary(20, spoken: true)
                == String(localized: "\(20.formatted()) characters, \(name(.veryStrong))"))
        #expect(model.lengthSummary(20) != model.lengthSummary(20, spoken: true))
        // The level is the meter's for the value shown, at every length.
        for length in RandomPasswordOptions.lengthRange {
            model.random.length = length
            #expect(model.lengthSummary(length) == shown(length, model.generated.strength), "length \(length)")
        }
        // The row's room: every level at the longest length, whatever the groups (review round 1).
        let longest = RandomPasswordOptions.lengthRange.upperBound
        #expect(model.lengthSummaryTemplates == PasswordStrength.allCases.map { shown(longest, $0) })
        // Lower case only: weak up to 13, fair from 14, strong from 19, very strong from 22.
        model.random = RandomPasswordOptions(length: 20, lowercase: true)
        let levels: [Int: PasswordStrength] = [13: .weak, 14: .fair, 18: .fair, 19: .strong, 21: .strong, 22: .veryStrong]
        for (length, level) in levels {
            #expect(model.lengthSummary(length) == shown(length, level), "length \(length)")
        }
    }

    @Test("The value area reserves its mode's longest output: length, word count and Regenerate never change it (#219)")
    func reservedValue() throws {
        let model = GeneratorModel(defaults: try Self.defaults())
        let password = GeneratorLayout.withoutLineBreaks(GeneratorLayout.longestRandom)
        #expect(model.reservedValue == password)
        model.random.length = RandomPasswordOptions.lengthRange.lowerBound
        model.regenerate()
        #expect(model.reservedValue == password)
        // A random value is drawn without break opportunities, like its template; copy and VoiceOver keep the value.
        #expect(model.generated.display == GeneratorLayout.withoutLineBreaks(model.generated.value))
        model.mode = .passphrase
        // A space splits the value back into its words unambiguously (four EFF words hold a hyphen).
        model.passphrase.separator = " "
        let longest = try WordList.effLarge().longestWordLength
        let passphrase = GeneratorLayout.longestPassphrase(model.passphrase, longestWordLength: longest)
        #expect(model.reservedValue == passphrase)
        model.passphrase.wordCount = PassphraseOptions.wordCountRange.lowerBound
        model.regenerate()
        #expect(model.reservedValue == passphrase)
        let words = model.generated.value.split(separator: " ").map(String.init)
        #expect(model.generated.display == GeneratorLayout.passphraseDisplay(words, separator: " "),
                "a passphrase breaks only between its words")
    }
}

#if os(iOS)
import UIKit

@MainActor
@Suite("Secure pasteboard")
struct SecurePasteboardTests {
    @Test("Copy puts the value on the general pasteboard (local-only, expiring: options set by the call)")
    func copy() {
        let value = "test-\(UUID().uuidString)"
        #expect(SecurePasteboard.copy(value))
        #expect(UIPasteboard.general.string == value)
        UIPasteboard.general.items = []
    }
}
#endif
