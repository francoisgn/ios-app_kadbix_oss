// SPDX-License-Identifier: MPL-2.0
import Foundation

/// Why a password cannot be generated.
public enum PasswordGeneratorError: Error, Equatable, Sendable {
    /// No character group is chosen.
    case noCharacterGroup
    /// The word list is not the expected one (missing, damaged).
    case wordListUnavailable
}

/// Strength label of a generated password, from its entropy. Thresholds: the « taille de clé équivalente en bits » of
/// ANSSI's guide ANSSI-PG-078 v2.0 (08/10/2021), table 3 p. 28 (≈ 65, ≈ 85, ≥ 100 bits); owner decision 2026-12-09
/// (#135, docs/DECISIONS.md `generator.strength_reference`), quotes in docs/research/PASSWORD-RECOMMENDATIONS.md.
public enum PasswordStrength: Int, Comparable, Sendable, CaseIterable {
    case weak, fair, strong, veryStrong

    /// The entropy at which this level starts, in bits: weak below 65, fair below 85, strong below 100, very strong
    /// from 100.
    public var minimumBits: Double {
        switch self {
        case .weak: 0
        case .fair: 65
        case .strong: 85
        case .veryStrong: 100
        }
    }

    /// The highest level whose minimum the entropy reaches.
    public init(entropyBits: Double) {
        self = Self.allCases.last { entropyBits >= $0.minimumBits } ?? .weak
    }

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// A generated password and what it is worth. The value never shows in descriptions (AGENTS.md §3.8).
public struct GeneratedPassword: Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public let value: String
    /// Entropy of the generator's output distribution, in bits (exact: every output is equally likely).
    public let entropyBits: Double
    /// The value as the generator's value area draws it: the same characters, with word joiners where a line must
    /// not break, so that it wraps like the area's template (#219, `GeneratorLayout`). Display only: copy, fill and
    /// VoiceOver use `value`.
    public let display: String
    public var strength: PasswordStrength { PasswordStrength(entropyBits: entropyBits) }

    init(value: String, entropyBits: Double, display: String) {
        self.value = value
        self.entropyBits = entropyBits
        self.display = display
    }

    public var description: String { "GeneratedPassword(\(value.count) characters, \(Int(entropyBits)) bits)" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: ["entropyBits": entropyBits], displayStyle: .struct) }
}

/// Options of the random mode.
public struct RandomPasswordOptions: Sendable, Equatable {
    public static let uppercase = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
    public static let lowercase = Array("abcdefghijklmnopqrstuvwxyz")
    public static let digits = Array("0123456789")
    /// Printable ASCII punctuation (the 32 characters between letters and digits in ASCII).
    public static let symbols = Array("!\"#$%&'()*+,-./:;<=>?@[\\]^_`{|}~")
    /// Characters easy to confuse when read or typed: 0 O o, 1 l I |.
    public static let lookAlikes = Set("0Oo1lI|")
    public static let lengthRange = 4...128

    public var length: Int
    public var uppercase: Bool
    public var lowercase: Bool
    public var digits: Bool
    public var symbols: Bool
    public var excludeLookAlikes: Bool

    /// The app's starting point: every group, and the ANSSI preset's 21 characters (docs/DECISIONS.md
    /// `generator.default_length`).
    public static let standard = RandomPasswordOptions(uppercase: true, lowercase: true, digits: true, symbols: true)

    /// Options; see each property. No group is on by default: the caller says which.
    public init(
        length: Int = 21, uppercase: Bool = false, lowercase: Bool = false, digits: Bool = false, symbols: Bool = false,
        excludeLookAlikes: Bool = false
    ) {
        self.length = length
        self.uppercase = uppercase
        self.lowercase = lowercase
        self.digits = digits
        self.symbols = symbols
        self.excludeLookAlikes = excludeLookAlikes
    }

    /// The chosen groups, look-alikes removed when asked; empty groups dropped.
    public var groups: [[Character]] {
        let chosen = [(uppercase, Self.uppercase), (lowercase, Self.lowercase), (digits, Self.digits), (symbols, Self.symbols)]
        return chosen.compactMap { isOn, group in
            guard isOn else { return nil }
            let kept = excludeLookAlikes ? group.filter { !Self.lookAlikes.contains($0) } : group
            return kept.isEmpty ? nil : kept
        }
    }

    /// Every character that may appear.
    public var alphabet: [Character] { groups.flatMap { $0 } }

    /// The length used: within `lengthRange`, and at least one character per chosen group.
    public var clampedLength: Int {
        min(max(length, Self.lengthRange.lowerBound, groups.count), Self.lengthRange.upperBound)
    }

    /// Entropy of the output: log2 of the number of strings of `clampedLength` over the alphabet that hold every chosen
    /// group, since the generator draws uniformly among exactly those strings.
    public var entropyBits: Double {
        Self.validStringsLog2(groupSizes: groups.map(\.count), length: clampedLength)
    }

    /// The level of the output at `length` with these groups (the length used being clamped as `clampedLength` does):
    /// the level the generator names next to its length (#220), the strength meter's for a value of that length.
    public func strength(atLength length: Int) -> PasswordStrength {
        var options = self
        options.length = length
        return PasswordStrength(entropyBits: options.entropyBits)
    }

    /// The shortest length in `lengthRange` whose level, with these groups, reaches `strength` (where each level
    /// starts, #135; the footer's very strong length); nil when no group is chosen or no length reaches it. Entropy
    /// grows with the length.
    public func shortestLength(for strength: PasswordStrength) -> Int? {
        guard !groups.isEmpty else { return nil }
        return Self.lengthRange.first { self.strength(atLength: $0) >= strength }
    }

    /// log2 of the count of strings of `length` over disjoint groups of these sizes holding each group at least once:
    /// inclusion-exclusion, Σ over subsets S of the groups of (−1)^|S| (N − |S's characters|)^length, computed in
    /// log space (N^length times a sum of ratios) so that 128 characters do not overflow.
    static func validStringsLog2(groupSizes: [Int], length: Int) -> Double {
        let total = Double(groupSizes.reduce(0, +))
        guard total > 0 else { return 0 }
        var sum = 0.0
        for mask in 0..<(1 << groupSizes.count) {
            let removed = groupSizes.indices.filter { mask & (1 << $0) != 0 }.reduce(0) { $0 + groupSizes[$1] }
            let sign = mask.nonzeroBitCount.isMultiple(of: 2) ? 1.0 : -1.0
            sum += sign * pow((total - Double(removed)) / total, Double(length))
        }
        return Double(length) * log2(total) + log2(sum)
    }
}

/// Options of the passphrase mode.
public struct PassphraseOptions: Sendable, Equatable {
    public static let wordCountRange = 3...20

    public var wordCount: Int
    public var separator: String
    /// Capitalises each word (no entropy added: the same for every output).
    public var capitalize: Bool
    /// Appends one random digit to one random word.
    public var includeDigit: Bool

    /// Options; see each property. Defaults: 8 words (Very Strong, #170) separated by "-".
    public init(wordCount: Int = 8, separator: String = "-", capitalize: Bool = false, includeDigit: Bool = false) {
        self.wordCount = wordCount
        self.separator = separator
        self.capitalize = capitalize
        self.includeDigit = includeDigit
    }

    /// A remembered word count as read back: itself within `wordCountRange`; missing or outside, the default (#170).
    public static func wordCount(stored: Int?) -> Int {
        if let stored, wordCountRange.contains(stored) { return stored }
        return PassphraseOptions().wordCount
    }

    /// The word count used, within `wordCountRange`.
    public var clampedWordCount: Int {
        min(max(wordCount, Self.wordCountRange.lowerBound), Self.wordCountRange.upperBound)
    }

    /// Entropy: log2(list size) per word, plus log2(10 × words) for the digit and its position.
    public func entropyBits(listSize: Int) -> Double {
        let words = Double(clampedWordCount)
        return words * log2(Double(listSize)) + (includeDigit ? log2(10 * words) : 0)
    }
}

/// Generates passwords and passphrases with the system's cryptographically secure generator. Sources:
/// `SystemRandomNumberGenerator` "uses a cryptographically secure algorithm whenever possible" (arc4random_buf(3) on
/// Apple platforms, getrandom(2) on Linux); `RandomNumberGenerator.next(upperBound:)`: "Every value in the range
/// 0..<upperBound is equally likely to be returned" (Swift standard library documentation, read 2026-12-06).
public enum PasswordGenerator {
    /// A random password: drawn uniformly over the alphabet, drawn again until every chosen group is present, so every
    /// valid password is equally likely (and `entropyBits` is exact).
    public static func random(_ options: RandomPasswordOptions) throws(PasswordGeneratorError) -> GeneratedPassword {
        var generator = SystemRandomNumberGenerator()
        return try random(options, using: &generator)
    }

    /// Same, with a given generator (tests).
    public static func random(
        _ options: RandomPasswordOptions, using generator: inout some RandomNumberGenerator
    ) throws(PasswordGeneratorError) -> GeneratedPassword {
        let groups = options.groups.map(Set.init)
        let alphabet = options.alphabet
        guard !alphabet.isEmpty else { throw .noCharacterGroup }
        let length = options.clampedLength
        while true {
            let candidate = (0..<length).map { _ in alphabet[pick(alphabet.count, using: &generator)] }
            if groups.allSatisfy({ group in candidate.contains(where: group.contains) }) {
                let value = String(candidate)
                return GeneratedPassword(
                    value: value, entropyBits: options.entropyBits, display: GeneratorLayout.withoutLineBreaks(value))
            }
        }
    }

    /// A passphrase from the EFF large word list.
    public static func passphrase(_ options: PassphraseOptions) throws(PasswordGeneratorError) -> GeneratedPassword {
        guard let list = WordList.effLargeShared else { throw .wordListUnavailable }
        var generator = SystemRandomNumberGenerator()
        return try passphrase(options, words: list, using: &generator)
    }

    /// Same, with a given list and generator (tests).
    public static func passphrase(
        _ options: PassphraseOptions, words list: WordList, using generator: inout some RandomNumberGenerator
    ) throws(PasswordGeneratorError) -> GeneratedPassword {
        guard !list.words.isEmpty else { throw .wordListUnavailable }
        let count = options.clampedWordCount
        var words = (0..<count).map { _ in list.words[pick(list.words.count, using: &generator)] }
        if options.capitalize { words = words.map { $0.prefix(1).uppercased() + $0.dropFirst() } }
        if options.includeDigit {
            let position = pick(count, using: &generator)
            words[position] += String(pick(10, using: &generator))
        }
        return GeneratedPassword(
            value: words.joined(separator: options.separator), entropyBits: options.entropyBits(listSize: list.words.count),
            display: GeneratorLayout.passphraseDisplay(words, separator: options.separator))
    }

    /// A uniform index in 0..<count.
    private static func pick(_ count: Int, using generator: inout some RandomNumberGenerator) -> Int {
        Int(generator.next(upperBound: UInt(count)))
    }
}
