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
        let visible = template.filter { $0 != GeneratorLayout.wordJoiner }
        let unit = digit ? 10 : 9
        let words = PassphraseOptions.wordCountRange.upperBound
        #expect(visible.count == words * unit + (words - 1) * separator.count)
        if !separator.isEmpty {
            let parts = visible.components(separatedBy: separator)
            #expect(parts.count == words)
            #expect(parts.allSatisfy { $0.count == unit })
        }
        // Drawn like a passphrase with these options: the same break opportunities.
        let word = String(repeating: "w", count: unit)
        #expect(template == GeneratorLayout.passphraseDisplay(Array(repeating: word, count: words), separator: separator))
    }

    @Test("A passphrase may break only at a space or hyphen separator, never inside a word (hyphenated EFF words)")
    func passphraseDisplay() {
        let words = ["drop-down", "yo-yo7"]
        #expect(GeneratorLayout.passphraseDisplay(words, separator: " ")
                == GeneratorLayout.withoutLineBreaks("drop-down") + " " + GeneratorLayout.withoutLineBreaks("yo-yo7"))
        #expect(GeneratorLayout.passphraseDisplay(words, separator: "-")
                == GeneratorLayout.withoutLineBreaks("drop-down") + "-" + GeneratorLayout.withoutLineBreaks("yo-yo7"))
        for separator in [".", "_", ""] {
            #expect(GeneratorLayout.passphraseDisplay(words, separator: separator)
                    == GeneratorLayout.withoutLineBreaks(words.joined(separator: separator)), "\(separator)")
        }
    }

    /// Greedy wrapping as UAX #14 simplifies for these strings: a line may break after a space or a hyphen unless a
    /// word joiner touches it; a run longer than the line wraps by character; joiners take no room; trailing spaces
    /// hang. A model, not the renderer: the hosted `GeneratorValueLayoutTests` checks the real one on the Mac.
    static func lines(_ text: String, width: Int) -> Int {
        let characters = Array(text)
        var runs: [(width: Int, fit: Int)] = []
        var current = (width: 0, fit: 0)
        for (index, character) in characters.enumerated() {
            guard character != GeneratorLayout.wordJoiner else { continue }
            current.width += 1
            current.fit = character == " " ? current.fit : current.width
            let joinedBefore = index > 0 && characters[index - 1] == GeneratorLayout.wordJoiner
            let joinedAfter = index + 1 < characters.count && characters[index + 1] == GeneratorLayout.wordJoiner
            if (character == " " || character == "-") && !joinedBefore && !joinedAfter {
                runs.append(current)
                current = (0, 0)
            }
        }
        if current.width > 0 { runs.append(current) }
        var count = 1
        var used = 0
        for run in runs {
            if used + run.fit <= width {
                used += run.width
            } else if run.fit <= width {
                count += 1
                used = run.width
            } else {
                if used > 0 { count += 1 }
                var left = run.width
                while left > width { count += 1; left -= width }
                used = left
            }
        }
        return count
    }

    @Test("Wrap model: breaks after a free space or hyphen, not around a joiner; long runs wrap by character")
    func wrapModel() {
        #expect(Self.lines("aaaa-bbbb", width: 6) == 2)
        #expect(Self.lines(GeneratorLayout.withoutLineBreaks("aaaa-bbbb"), width: 6) == 2, "9 characters by character")
        #expect(Self.lines("aaa-bbb-ccc", width: 8) == 2)
        #expect(Self.lines(GeneratorLayout.withoutLineBreaks("aaa-bbb-ccc"), width: 8) == 2)
        #expect(Self.lines("aaaaa-bbbbb-ccccc", width: 8) == 3)
        #expect(Self.lines(GeneratorLayout.withoutLineBreaks("aaaaa-bbbbb-ccccc"), width: 8) == 3)
        #expect(Self.lines("ab cd ", width: 2) == 2, "a trailing space hangs")
    }

    @Test(
        "No passphrase takes more lines than its template, at any width, hyphenated words included (#219)",
        arguments: ["-", " ", ".", "_", ""])
    func passphraseWithinTemplate(separator: String) throws {
        // The four hyphenated EFF words, a word of the longest length and a short one.
        let list = WordList(words: ["drop-down", "felt-tip", "t-shirt", "yo-yo", "abcdefghi", "ab"])
        var rng = SplitMix64(state: 11)
        for digit in [false, true] {
            for count in [3, 12, 20] {
                let options = PassphraseOptions(wordCount: count, separator: separator, includeDigit: digit)
                let template = GeneratorLayout.longestPassphrase(options, longestWordLength: list.longestWordLength)
                for _ in 0..<60 {
                    let display = try PasswordGenerator.passphrase(options, words: list, using: &rng).display
                    for width in 4...40 where Self.lines(display, width: width) > Self.lines(template, width: width) {
                        Issue.record("\(count) words, separator \"\(separator)\", digit \(digit), width \(width)")
                        return
                    }
                }
            }
        }
    }

    @Test("A random value takes exactly its template's lines at 128 characters, symbols included (#219)")
    func randomWithinTemplate() throws {
        var rng = SplitMix64(state: 12)
        let template = GeneratorLayout.withoutLineBreaks(GeneratorLayout.longestRandom)
        for options in [RandomPasswordOptions(length: 128, symbols: true), .init(length: 128, lowercase: true, symbols: true)] {
            let display = try PasswordGenerator.random(options, using: &rng).display
            #expect(display == GeneratorLayout.withoutLineBreaks(display.filter { $0 != GeneratorLayout.wordJoiner }))
            for width in 4...40 {
                #expect(Self.lines(display, width: width) == Self.lines(template, width: width), "width \(width)")
            }
        }
    }
}
