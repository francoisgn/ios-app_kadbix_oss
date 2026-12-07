// SPDX-License-Identifier: MPL-2.0
import Foundation

/// A word list for passphrases.
public struct WordList: Sendable, Equatable {
    public let words: [String]

    /// The EFF large word list (7,776 words), shipped as published: https://www.eff.org/files/2016/07/18/
    /// eff_large_wordlist.txt (docs/THIRD-PARTY.md; docs/DECISIONS.md generator.wordlist). Lines are
    /// "<five dice digits><tab><word>".
    public static func effLarge() throws(PasswordGeneratorError) -> WordList {
        guard let data = effLargeData(), let text = String(data: data, encoding: .utf8) else {
            throw .wordListUnavailable
        }
        let words = text.split(separator: "\n").compactMap { line -> String? in
            let fields = line.split(separator: "\t")
            return fields.count == 2 ? String(fields[1]) : nil
        }
        guard words.count == 7_776, Set(words).count == words.count else { throw .wordListUnavailable }
        return WordList(words: words)
    }

    /// The list, read once per process (7,776 lines); nil when it could not be read.
    static let effLargeShared: WordList? = try? effLarge()

    /// The list's file as shipped (its SHA-256 is pinned in the tests).
    static func effLargeData() -> Data? {
        Bundle.module.url(forResource: "eff_large_wordlist", withExtension: "txt").flatMap { try? Data(contentsOf: $0) }
    }
}
