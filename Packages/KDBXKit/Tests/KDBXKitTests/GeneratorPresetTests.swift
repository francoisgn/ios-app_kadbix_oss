// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import KDBXKit

/// The generator's presets (#136): each option set satisfies the rule its source states, as quoted in
/// docs/research/PASSWORD-RECOMMENDATIONS.md, and equals the values recorded there.
@Suite("Generator presets", .timeLimit(.minutes(1)))
struct GeneratorPresetTests {
    /// The research file, read in place (four folders up), its line breaks made spaces: a quote may wrap.
    static func research() throws -> String {
        var root = URL(filePath: #filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appending(path: "docs/research/PASSWORD-RECOMMENDATIONS.md"), encoding: .utf8)
    }

    static func onOneLine(_ text: String) -> String { text.split(whereSeparator: \.isWhitespace).joined(separator: " ") }

    static func preset(_ id: GeneratorPreset.Kind) throws -> GeneratorPreset {
        try #require(GeneratorPreset.all.first { $0.id == id }, "\(id)")
    }

    @Test("One preset per source read, ANSSI first")
    func order() {
        #expect(GeneratorPreset.all.map(\.id) == [.anssi, .nist, .cccs, .windowsLAPS, .wpa2])
        #expect(GeneratorPreset.all.map(\.shortName) == ["ANSSI", "NIST", "CCCS", "LAPS", "WPA2"])
    }

    /// What a source states: the words that carry the figure, and the figure.
    struct Rule: Sendable, CustomTestStringConvertible {
        let id: GeneratorPreset.Kind
        let words: String
        let shortest: Int
        var testDescription: String { "\(id): \(words)" }
    }

    @Test("Password: the shortest length the quoted text allows, or its default, from every character group", arguments: [
        // « supérieure à 20 »: more than 20, so 21.
        Rule(id: .anssi, words: "supérieure à 20 caractères", shortest: 21),
        Rule(id: .nist, words: "a minimum of 15 characters", shortest: 15),
        Rule(id: .cccs, words: "a minimum of 12 characters", shortest: 12),
        Rule(id: .windowsLAPS, words: "defaults to 14 characters", shortest: 14),
        // A warning, not a recommended length (owner decision, docs/DECISIONS.md generator.preset_wpa2).
        Rule(id: .wpa2, words: "less than about 20 characters is unlikely to deter attacks", shortest: 20)
    ])
    func password(rule: Rule) throws {
        let preset = try Self.preset(rule.id)
        #expect(preset.quotes.contains { $0.text.contains(rule.words) }, "the figure is in a quote")
        let expected = RandomPasswordOptions(length: rule.shortest, uppercase: true, lowercase: true, digits: true, symbols: true)
        #expect(preset.random == expected)
        var rng = PasswordGeneratorTests.SplitMix64(state: UInt64(rule.shortest))
        for _ in 0..<500 {
            let value = try PasswordGenerator.random(preset.random, using: &rng).value
            #expect(value.count == rule.shortest)
            for group in preset.random.groups { #expect(value.contains { group.contains($0) }) }
        }
    }

    @Test("Passphrase: the word count of the quoted text; none for a source whose quotes give no count", arguments: [
        Rule(id: .cccs, words: "at least 4 words", shortest: 4),
        Rule(id: .windowsLAPS, words: "defaults to 6 words", shortest: 6)
    ])
    func passphrase(rule: Rule) throws {
        let preset = try Self.preset(rule.id)
        #expect(preset.quotes.contains { $0.text.contains(rule.words) }, "the figure is in a quote")
        #expect(preset.passphrase == PassphraseOptions(wordCount: rule.shortest))
        #expect(GeneratorPreset.all.filter { $0.passphrase == nil }.map(\.id) == [.anssi, .nist, .wpa2])
    }

    @Test("CCCS passphrase: « at least 4 words and 15 characters », even with the list's shortest words")
    func passphraseLength() throws {
        let preset = try Self.preset(.cccs)
        let options = try #require(preset.passphrase)
        #expect(preset.quotes.contains { $0.text.contains("4 words and 15 characters") })
        let words = try WordList.effLarge().words
        let shortest = try #require(words.map(\.count).min())
        let list = WordList(words: words.filter { $0.count == shortest })
        var rng = PasswordGeneratorTests.SplitMix64(state: 15)
        for _ in 0..<100 {
            #expect(try PasswordGenerator.passphrase(options, words: list, using: &rng).value.count >= 15)
        }
    }

    @Test("The level is the generator's own: ANSSI's preset is very strong, on the scale of ANSSI's table 3 (#135)")
    func strength() throws {
        let levels = try GeneratorPreset.Kind.allCases.map { PasswordStrength(entropyBits: try Self.preset($0).random.entropyBits) }
        #expect(levels == [.veryStrong, .strong, .fair, .strong, .veryStrong])
    }

    @Test("WPA2: every character the preset can draw is allowed, 8 to 63 characters encoded 32 to 126 (802.11i, through CWNP)")
    func wpa2Characters() throws {
        let preset = try Self.preset(.wpa2)
        #expect(preset.quotes.contains { $0.text.contains("between 8 and 63 ASCII-encoded characters") })
        #expect(preset.quotes.contains { $0.text.contains("in the range of 32 to 126 (decimal), inclusive") })
        #expect((8...63).contains(preset.random.clampedLength))
        // The whole alphabet, so every value: nothing has to be left out of the four groups.
        #expect(preset.random.alphabet.count == 94)
        for character in preset.random.alphabet {
            #expect((32...126).contains(character.asciiValue ?? 0), "\(character)")
        }
    }

    @Test("Only WPA2 rests on a secondary source: the standard has not been read (#148)")
    func secondarySource() {
        #expect(GeneratorPreset.all.filter(\.source.isSecondary).map(\.id) == [.wpa2])
    }

    @Test("Every quote, address, title and date stands in the research file, word for word")
    func quotesRecorded() throws {
        let research = Self.onOneLine(try Self.research())
        #expect(!GeneratorPreset.all.isEmpty)
        for preset in GeneratorPreset.all {
            #expect(!preset.quotes.isEmpty, "\(preset.id)")
            for quote in preset.quotes {
                #expect(research.contains(quote.text), "\(preset.id): \(quote.text)")
                #expect(!quote.section.isEmpty)
            }
            let source = preset.source
            #expect(research.contains(source.url), "\(source.url)")
            #expect(research.contains(source.title), "\(source.title)")
            #expect(research.contains("read \(source.read)"), "\(source.read)")
            let url = try #require(URL(string: source.url))
            #expect(url.scheme == "https")
        }
    }

    @Test("The options equal the values recorded for each preset in the research file")
    func valuesRecorded() throws {
        #expect(!GeneratorPreset.all.isEmpty)
        let lines = try Self.research().split(separator: "\n")
        for preset in GeneratorPreset.all {
            let words = preset.passphrase.map { "\($0.wordCount) words, `\($0.separator)`" } ?? "none"
            let row = "| \(preset.shortName) | \(preset.random.length) characters, 4 groups | \(words) |"
            #expect(lines.filter { $0.hasPrefix(row) }.count == 1, "\(row)")
        }
    }
}
