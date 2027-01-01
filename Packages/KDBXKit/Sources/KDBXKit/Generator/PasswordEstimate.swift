// SPDX-License-Identifier: MPL-2.0
import Foundation

extension PasswordStrength {
    /// What a typed password would be worth if it had been drawn at random, in bits: its length times log2 of the number of
    /// characters of the kinds it uses, as ANSSI-PG-078 v2.0 table 3 counts (docs/research/PASSWORD-RECOMMENDATIONS.md).
    /// An estimate, not a bound: what a person chose is usually worth less, and a script with more characters than the
    /// generator's groups (kanji) may be worth more. From its third character on, a run or a sequence ("aaaa", "4321") adds
    /// nothing. A value from the generator has its exact entropy (`GeneratedPassword.entropyBits`): use that one.
    public static func estimatedBits(typed password: String) -> Double {
        var kinds = Set<Kind>()
        var counted = 0
        var previous: UInt32?
        var step: Int64?
        for character in password {
            let kind = Kind(character)
            kinds.insert(kind)
            let scalar = character.unicodeScalars.first?.value ?? 0
            let newStep = previous.map { Int64(scalar) - Int64($0) }
            let follows = newStep.map { abs($0) <= 1 && $0 == step } ?? false
            if !follows { counted += 1 }
            step = newStep
            previous = scalar
        }
        let pool = kinds.reduce(0) { $0 + $1.size }
        return pool == 0 ? 0 : Double(counted) * log2(Double(pool))
    }

    /// The generator's groups. A letter with an accent counts as a plain one, anything else as a symbol: the
    /// estimate stays low rather than high.
    private enum Kind: Hashable {
        case uppercase, lowercase, digit, symbol

        init(_ character: Character) {
            self = switch character {
            case _ where character.isUppercase: .uppercase
            case _ where character.isLowercase: .lowercase
            case _ where character.isWholeNumber: .digit
            default: .symbol
            }
        }

        var size: Int {
            switch self {
            case .uppercase: RandomPasswordOptions.uppercase.count
            case .lowercase: RandomPasswordOptions.lowercase.count
            case .digit: RandomPasswordOptions.digits.count
            case .symbol: RandomPasswordOptions.symbols.count
            }
        }
    }
}
