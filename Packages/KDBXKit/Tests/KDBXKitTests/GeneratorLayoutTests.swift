// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import KDBXKit

/// The room the generator reserves for its value (#219, owner decision « Max par mode »): the longest output of each
/// mode, laid out like the value itself, so that no length, word count or new value changes the area's height.
@Suite("Generator layout", .timeLimit(.minutes(1)))
struct GeneratorLayoutTests {
    typealias SplitMix64 = PasswordGeneratorTests.SplitMix64

    @Test("A random value is shown without any line-break opportunity: a word joiner between characters, nothing else")
    func withoutLineBreaks() {
        let shown = GeneratorLayout.withoutLineBreaks("a-b/c d")
        #expect(shown == "a\u{2060}-\u{2060}b\u{2060}/\u{2060}c\u{2060} \u{2060}d")
        #expect(shown.filter { $0 != "\u{2060}" } == "a-b/c d", "the characters, in order, unchanged")
        #expect(GeneratorLayout.withoutLineBreaks("").isEmpty)
        #expect(GeneratorLayout.withoutLineBreaks("x") == "x")
    }

    @Test("Password mode reserves the longest length: 128 characters, none of them a break opportunity")
    func longestRandom() {
        let longest = GeneratorLayout.longestRandom
        #expect(longest.count == RandomPasswordOptions.lengthRange.upperBound)
        #expect(longest.allSatisfy { $0 == "W" })
    }

    @Test("The EFF list's longest word, the passphrase template's unit")
    func longestWord() throws {
        let list = try WordList.effLarge()
        let longest = list.longestWordLength
        #expect(list.words.contains { $0.count == longest })
        #expect(list.words.allSatisfy { $0.count <= longest })
        #expect(WordList(words: []).longestWordLength == 0)
    }

    @Test(
        "Passphrase mode reserves 20 words of the longest length, with the chosen separator, one more character with a digit",
        arguments: ["-", " ", ".", "_", ""], [false, true])
    func longestPassphrase(separator: String, digit: Bool) {
        let options = PassphraseOptions(wordCount: 3, separator: separator, capitalize: true, includeDigit: digit)
        let template = GeneratorLayout.longestPassphrase(options, longestWordLength: 9)
        let unit = digit ? 10 : 9
        let words = PassphraseOptions.wordCountRange.upperBound
        #expect(template.count == words * unit + (words - 1) * separator.count)
        if !separator.isEmpty {
            let parts = template.components(separatedBy: separator)
            #expect(parts.count == words)
            #expect(parts.allSatisfy { $0.count == unit })
        }
    }

    @Test("Every passphrase fits its template: no more words, none longer, the same separator (#219)", arguments: [1, 2, 3])
    func passphraseWithinTemplate(seed: UInt64) throws {
        var rng = SplitMix64(state: seed)
        let list = try WordList.effLarge()
        for count in PassphraseOptions.wordCountRange {
            // A space splits both unambiguously (no EFF word holds one; four hold a hyphen).
            let options = PassphraseOptions(wordCount: count, separator: " ", capitalize: seed == 2, includeDigit: seed != 1)
            let template = GeneratorLayout.longestPassphrase(options, longestWordLength: list.longestWordLength)
            let unit = try #require(template.split(separator: " ").first?.count)
            let value = try PasswordGenerator.passphrase(options, words: list, using: &rng).value
            let parts = value.split(separator: " ")
            #expect(parts.count <= template.split(separator: " ").count)
            #expect(parts.allSatisfy { $0.count <= unit }, "\(count) words")
        }
    }
}
