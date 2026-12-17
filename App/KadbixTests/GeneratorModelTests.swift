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
        model.passphrase.wordCount = 8
        let value = model.generated.value
        let again = GeneratorModel(defaults: defaults)
        #expect(again.mode == .passphrase)
        #expect(again.passphrase.wordCount == 8)
        #expect(again.random.length == 32)
        #expect(again.random.symbols == false)
        let stored = defaults.dictionaryRepresentation().values.map { "\($0)" }.joined()
        #expect(!stored.contains(value), "no generated value in the stored options")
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

    @Test("Strength follows the options: 4 lower-case letters are weak, 20 characters of every group very strong")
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
