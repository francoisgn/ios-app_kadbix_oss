// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import KDBXKit

/// Password and passphrase generator (#97): uniform choice from the system CSPRNG, every chosen group present,
/// exclusions honoured, exact entropy. Expected values: Fixtures/vectors/generator.json (tests.vectors).
@Suite("Password generator", .timeLimit(.minutes(1)))
struct PasswordGeneratorTests {
    static let vectors = TestVectors.load("generator")

    static func vector(_ id: String) throws -> TestVector {
        try #require(vectors.first { $0.string("id") == id }, "\(id)")
    }

    /// A deterministic generator for the statistical tests (SplitMix64: Steele, Lea, Flood, OOPSLA 2014).
    struct SplitMix64: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var value = state
            value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
            value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
            return value ^ (value >> 31)
        }
    }

    @Test("The EFF word list ships as published: 7,776 distinct words, pinned SHA-256")
    func wordList() throws {
        let vector = try Self.vector("eff-wordlist")
        let list = try WordList.effLarge()
        #expect(list.words.count == vector.int("words"))
        #expect(Set(list.words).count == list.words.count)
        #expect(list.words.first == vector.string("first"))
        #expect(list.words.last == vector.string("last"))
        #expect(PlatformCrypto.sha256([UInt8](try #require(WordList.effLargeData()))) == vector.hex("sha256"))
    }

    @Test("Random: the requested length, only the chosen alphabet, every chosen group present", arguments: [4, 8, 20, 128])
    func randomShape(length: Int) throws {
        var rng = SplitMix64(state: UInt64(length))
        let options = RandomPasswordOptions(length: length, uppercase: true, lowercase: true, digits: true, symbols: true)
        let alphabet = Set(options.alphabet)
        for _ in 0..<500 {
            let password = try PasswordGenerator.random(options, using: &rng).value
            #expect(password.count == length)
            #expect(password.allSatisfy(alphabet.contains))
            for group in options.groups {
                #expect(password.contains { group.contains($0) }, "\(group)")
            }
        }
    }

    @Test("Length is raised to the number of chosen groups and kept within 4...128")
    func clamping() throws {
        var rng = SplitMix64(state: 1)
        #expect(try PasswordGenerator.random(.init(length: 1, lowercase: true), using: &rng).value.count == 4)
        #expect(try PasswordGenerator.random(.init(length: 500, lowercase: true), using: &rng).value.count == 128)
        #expect(RandomPasswordOptions(length: 2, uppercase: true, lowercase: true, digits: true, symbols: true).clampedLength == 4)
    }

    @Test("No group chosen is refused, never an empty password")
    func noGroup() {
        var rng = SplitMix64(state: 2)
        #expect(throws: PasswordGeneratorError.noCharacterGroup) {
            try PasswordGenerator.random(.init(length: 10, uppercase: false, lowercase: false), using: &rng)
        }
    }

    @Test("Look-alikes (0 O o 1 l I |) never appear when excluded")
    func lookAlikes() throws {
        var rng = SplitMix64(state: 3)
        let options = RandomPasswordOptions(
            length: 64, uppercase: true, lowercase: true, digits: true, symbols: true, excludeLookAlikes: true)
        for _ in 0..<300 {
            let password = try PasswordGenerator.random(options, using: &rng).value
            #expect(!password.contains { "0Oo1lI|".contains($0) })
        }
    }

    @Test("Characters are uniform: chi-square of 260,000 lower-case draws within the 99.9 % bound (25 d.f.)")
    func uniformity() throws {
        var rng = SplitMix64(state: 42)
        var counts: [Character: Int] = [:]
        for _ in 0..<10_000 {
            for character in try PasswordGenerator.random(.init(length: 26, lowercase: true), using: &rng).value {
                counts[character, default: 0] += 1
            }
        }
        #expect(counts.count == 26)
        let expected = 10_000.0
        let chiSquare = counts.values.reduce(0) { $0 + pow(Double($1) - expected, 2) / expected }
        // Critical value of chi-square with 25 degrees of freedom at p = 0.001: 52.62 (standard tables).
        #expect(chiSquare < 52.62, "\(chiSquare)")
    }

    @Test("Several groups: every position follows the uniform law over valid strings (none is kept for a group)")
    func multiGroupUniformity() throws {
        // Upper case and digits, length 4. Among the 36^4 − 26^4 − 10^4 valid strings, those with a digit at a given
        // position number 10 × (36^3 − 10^3) (the other three must not all be digits): p ≈ 0.3765 at every position.
        var rng = SplitMix64(state: 9)
        let options = RandomPasswordOptions(length: 4, uppercase: true, digits: true)
        let samples = 200_000
        var digitsAt = [Int](repeating: 0, count: 4)
        for _ in 0..<samples {
            for (position, character) in try PasswordGenerator.random(options, using: &rng).value.enumerated()
            where character.isNumber {
                digitsAt[position] += 1
            }
        }
        let withDigit: Double = 10 * (46_656 - 1_000)  // 10 × (36^3 − 10^3)
        let valid: Double = 1_679_616 - 456_976 - 10_000  // 36^4 − 26^4 − 10^4
        let probability = withDigit / valid
        let mean = Double(samples) * probability
        let deviation = (Double(samples) * probability * (1 - probability)).squareRoot()
        for count in digitsAt {
            #expect(abs(Double(count) - mean) < 5 * deviation, "\(digitsAt), expected \(mean)")
        }
    }

    @Test("The public entry points draw from the system generator: two values differ")
    func systemGenerator() throws {
        #expect(try PasswordGenerator.random(.standard).value != PasswordGenerator.random(.standard).value)
        #expect(try PasswordGenerator.passphrase(.init()).value != PasswordGenerator.passphrase(.init()).value)
    }

    @Test("Entropy: exact for one group; for several groups, the count of valid strings (inclusion-exclusion)")
    func entropy() throws {
        let vector = try Self.vector("entropy-lowercase-10")
        let bits = RandomPasswordOptions(length: 10, lowercase: true).entropyBits
        #expect(abs(bits - (Double(vector.string("bits")) ?? -1)) < 1e-9)
        // Brute force on small alphabets: groups of 2 and 3 symbols, length 3.
        let groups = [2, 3]
        var valid = 0
        let all = 5
        for first in 0..<all {
            for second in 0..<all {
                for third in 0..<all {
                    let picks = [first, second, third]
                    if picks.contains(where: { $0 < 2 }) && picks.contains(where: { $0 >= 2 }) { valid += 1 }
                }
            }
        }
        #expect(abs(RandomPasswordOptions.validStringsLog2(groupSizes: groups, length: 3) - log2(Double(valid))) < 1e-9)
    }

    @Test("Passphrase: word count, separator, words from the list, exact entropy")
    func passphrase() throws {
        var rng = SplitMix64(state: 7)
        let list = try WordList.effLarge()
        let words = Set(list.words)
        // A space never occurs in the list (four EFF words contain a hyphen), so it splits the result unambiguously.
        let spaced = try PasswordGenerator.passphrase(.init(wordCount: 6, separator: " "), words: list, using: &rng)
        let spacedParts = spaced.value.split(separator: " ").map(String.init)
        #expect(spacedParts.count == 6)
        #expect(spacedParts.allSatisfy(words.contains))
        let vector = try Self.vector("entropy-passphrase-6")
        #expect(abs(spaced.entropyBits - (Double(vector.string("bits")) ?? -1)) < 1e-9)
    }

    @Test("The default passphrase has 8 words and reads Very Strong (#170)")
    func defaultPassphrase() throws {
        let vector = try Self.vector("entropy-passphrase-8")
        #expect(PassphraseOptions().wordCount == vector.int("words"))
        let generated = try PasswordGenerator.passphrase(.init())
        #expect(abs(generated.entropyBits - (Double(vector.string("bits")) ?? -1)) < 1e-9)
        #expect(PasswordStrength(entropyBits: generated.entropyBits) == .veryStrong)
    }

    @Test("A stored word count is kept within 3…20; missing or outside reads as the default (#170)", arguments: [
        (nil, 8), (-1, 8), (0, 8), (2, 8), (3, 3), (6, 6), (20, 20), (21, 8), (50, 8)
    ] as [(Int?, Int)])
    func storedWordCount(stored: Int?, read: Int) {
        #expect(PassphraseOptions.wordCount(stored: stored) == read)
    }

    @Test("Passphrase options: capitalised words, one digit appended to one word, entropy counts the digit")
    func passphraseOptions() throws {
        var rng = SplitMix64(state: 8)
        let list = try WordList.effLarge()
        let generated = try PasswordGenerator.passphrase(
            .init(wordCount: 6, separator: " ", capitalize: true, includeDigit: true), words: list, using: &rng)
        let parts = generated.value.split(separator: " ").map(String.init)
        #expect(parts.count == 6)
        #expect(parts.allSatisfy { $0.first?.isUppercase == true })
        #expect(parts.filter { $0.last?.isNumber == true }.count == 1)
        let vector = try Self.vector("entropy-passphrase-6-digit")
        #expect(abs(generated.entropyBits - (Double(vector.string("bits")) ?? -1)) < 1e-9)
    }

    @Test("Strength labels from the documented thresholds")
    func strength() throws {
        let vector = try Self.vector("strength-thresholds")
        let (weak, fair, strong) = (Double(vector.int("weak")), Double(vector.int("fair")), Double(vector.int("strong")))
        #expect(PasswordStrength(entropyBits: weak - 0.1) == .weak)
        #expect(PasswordStrength(entropyBits: weak) == .fair)
        #expect(PasswordStrength(entropyBits: fair) == .strong)
        #expect(PasswordStrength(entropyBits: strong) == .veryStrong)
    }

    @Test(
        "Where each level starts: the shortest length reaching it (ANSSI figures, #135)",
        arguments: [
            "landmarks-all", "landmarks-alnum", "landmarks-lowercase", "landmarks-digits", "landmarks-symbols",
            "landmarks-alnum-no-look-alikes", "landmarks-digits-no-look-alikes"
        ]
    )
    func landmarks(id: String) throws {
        let vector = try Self.vector(id)
        let groups = Set(vector.string("groups").split(separator: ",").map(String.init))
        let options = RandomPasswordOptions(
            uppercase: groups.contains("uppercase"), lowercase: groups.contains("lowercase"), digits: groups.contains("digits"),
            symbols: groups.contains("symbols"), excludeLookAlikes: vector.string("excludeLookAlikes") == "true")
        #expect(options.shortestLength(for: .fair) == vector.int("fair"))
        #expect(options.shortestLength(for: .strong) == vector.int("strong"))
        #expect(options.shortestLength(for: .veryStrong) == vector.int("veryStrong"))
        #expect(options.shortestLength(for: .weak) == RandomPasswordOptions.lengthRange.lowerBound)
    }

    @Test(
        "The level named next to the length changes exactly where each level starts, for every group set (#220)",
        arguments: [
            "landmarks-all", "landmarks-alnum", "landmarks-lowercase", "landmarks-digits", "landmarks-symbols",
            "landmarks-alnum-no-look-alikes", "landmarks-digits-no-look-alikes"
        ]
    )
    func lengthLevel(id: String) throws {
        let vector = try Self.vector(id)
        let groups = Set(vector.string("groups").split(separator: ",").map(String.init))
        let options = RandomPasswordOptions(
            uppercase: groups.contains("uppercase"), lowercase: groups.contains("lowercase"), digits: groups.contains("digits"),
            symbols: groups.contains("symbols"), excludeLookAlikes: vector.string("excludeLookAlikes") == "true")
        let starts: [(PasswordStrength, Int)] = [
            (.fair, vector.int("fair")), (.strong, vector.int("strong")), (.veryStrong, vector.int("veryStrong"))
        ]
        for (level, start) in starts {
            #expect(options.strength(atLength: start) == level, "\(level) from \(start)")
            let below = try #require(PasswordStrength(rawValue: level.rawValue - 1))
            #expect(options.strength(atLength: start - 1) == below, "\(below) at \(start - 1)")
        }
        #expect(options.strength(atLength: RandomPasswordOptions.lengthRange.lowerBound) == .weak)
        #expect(options.strength(atLength: RandomPasswordOptions.lengthRange.upperBound) == .veryStrong)
        // Outside the range, the length used (`clampedLength`) gives the level, as it gives the value.
        #expect(options.strength(atLength: 1) == options.strength(atLength: RandomPasswordOptions.lengthRange.lowerBound))
        #expect(options.strength(atLength: 1_000) == .veryStrong)
    }

    @Test("The level next to the length is the strength meter's: the generated value's level at every length (#220)")
    func lengthLevelMatchesMeter() throws {
        var rng = SplitMix64(state: 220)
        for groups in [RandomPasswordOptions.standard, RandomPasswordOptions(lowercase: true, digits: true)] {
            for length in RandomPasswordOptions.lengthRange {
                var options = groups
                options.length = length
                let generated = try PasswordGenerator.random(options, using: &rng)
                #expect(groups.strength(atLength: length) == generated.strength, "length \(length)")
            }
        }
        #expect(RandomPasswordOptions().strength(atLength: 20) == .weak, "no group: nothing to generate, nothing to praise")
    }

    @Test("Level starts: none without a group; each level starts at its ANSSI figure")
    func landmarksOutOfReach() {
        #expect(RandomPasswordOptions().shortestLength(for: .fair) == nil)
        #expect(PasswordStrength.veryStrong.minimumBits == 100)
        #expect(PasswordStrength.weak.minimumBits == 0)
    }

    @Test("Generated values never show in descriptions (AGENTS.md §3.8)")
    func noLeak() throws {
        var rng = SplitMix64(state: 9)
        let generated = try PasswordGenerator.random(.init(length: 24, lowercase: true, digits: true), using: &rng)
        #expect(!String(describing: generated).contains(generated.value))
        #expect(!String(reflecting: generated).contains(generated.value))
    }
}
