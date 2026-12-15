// SPDX-License-Identifier: MPL-2.0

/// The room the generator reserves for its value (#219, docs/DECISIONS.md `generator.value_height`): the longest output
/// of the current mode, drawn hidden behind the value in the same monospaced font, so that the area keeps one height
/// whatever the length, the word count or the value drawn. Every character of a monospaced font has the same advance,
/// so the longest output's line count bounds every shorter one's, provided both wrap the same way (below).
public enum GeneratorLayout {
    /// U+2060 WORD JOINER, meant to keep its neighbours on one line. Not cited from the Unicode standard (not read for
    /// this change): `GeneratorValueLayoutTests`, hosted on the Mac, measures the renderer and fails if it ignores it.
    static let wordJoiner: Character = "\u{2060}"

    /// The value with a word joiner between its characters, for display only (never copied, never read by VoiceOver).
    /// A random password holds symbols (`-`, `/`, `?`…) after which a line may break, so it would wrap early and take
    /// more lines than the 128-character template; joined, it has no break opportunity and wraps by character, as an
    /// over-long word does ("wrapping occurs at word boundaries, unless the word doesn't fit on a single line", Apple,
    /// NSLineBreakMode.byWordWrapping, read 2026-12-15), filling each line like the template.
    public static func withoutLineBreaks(_ value: String) -> String {
        var joined = ""
        for character in value {
            if !joined.isEmpty { joined.append(wordJoiner) }
            joined.append(character)
        }
        return joined
    }

    /// The longest random password: `RandomPasswordOptions.lengthRange.upperBound` letters, one over-long word that wraps by
    /// character like a joined value.
    public static let longestRandom = String(repeating: "W", count: RandomPasswordOptions.lengthRange.upperBound)

    /// The longest passphrase with these options, drawn like one (`passphraseDisplay`): the most words
    /// (`PassphraseOptions.wordCountRange`), each as long as the list's longest word, one character more when a digit
    /// may be appended (to any word, so every word gets the room). With a space or hyphen separator every line breaks
    /// between words, and greedy wrapping puts at least as many words of at most this length on each line; with any
    /// other separator both wrap by character and the template has the most characters. Either way no passphrase
    /// takes more lines.
    public static func longestPassphrase(_ options: PassphraseOptions, longestWordLength: Int) -> String {
        let word = String(repeating: "w", count: longestWordLength + (options.includeDigit ? 1 : 0))
        return passphraseDisplay(Array(repeating: word, count: PassphraseOptions.wordCountRange.upperBound),
                                 separator: options.separator)
    }

    /// A passphrase as the value area draws it. A line may break only at a space or hyphen separator, never inside a
    /// word: four EFF words hold a hyphen (drop-down, felt-tip, t-shirt, yo-yo), which would otherwise add a break the
    /// template does not have. Other separators (`.`, `_`, none) give no break between words: the whole passphrase is
    /// joined and wraps by character, like its template.
    public static func passphraseDisplay(_ words: [String], separator: String) -> String {
        guard separator == " " || separator == "-" else { return withoutLineBreaks(words.joined(separator: separator)) }
        return words.map(withoutLineBreaks).joined(separator: separator)
    }
}

extension WordList {
    /// The length of the list's longest word, in characters (the passphrase template's unit, #219).
    public var longestWordLength: Int { words.map(\.count).max() ?? 0 }
}
