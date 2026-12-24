// SPDX-License-Identifier: MPL-2.0

// Which typed keys the editor takes as the same (#340, docs/DECISIONS.md `entry.equal_keys`). KeePass 2.62 holds one
// field for two keys its comparison takes as equal and drops the other value (docs/specs/KDBX-NOTES.md G31, measured
// pairs in Tests/KDBXKitTests/Fixtures/keepass-2.62-keys). Fixed tables and `String ==` only, no Foundation and no
// locale: the same key gets the same answer on every platform and for every user.

extension EntryDraft {
    /// The key as compared with the others: two keys are one for the editor when their comparable forms are `==`.
    /// Case counts (`Token`, `token`). Never written: a key is stored as typed.
    static func comparableKey(_ key: String) -> String {
        var visible = String.UnicodeScalarView()
        visible.append(contentsOf: key.unicodeScalars.filter { !isIgnoredInKeys($0) })
        // By character, so a letter with an accent of its own is not spelled out: KeePass keeps `ǽ` and `aé` apart.
        return String(visible).reduce(into: "") { $0 += lettersSpelledOut[$1] ?? String($1) }
    }

    /// The single letters KeePass reads as several.
    private static let lettersSpelledOut: [Character: String] = [
        "\u{DF}": "ss", "\u{C6}": "AE", "\u{E6}": "ae", "\u{152}": "OE", "\u{153}": "oe", "\u{DE}": "TH", "\u{FE}": "th",
        "\u{132}": "IJ", "\u{133}": "ij",
        "\u{1C4}": "D\u{17D}", "\u{1C5}": "D\u{17E}", "\u{1C6}": "d\u{17E}",
        "\u{1C7}": "LJ", "\u{1C8}": "Lj", "\u{1C9}": "lj", "\u{1CA}": "NJ", "\u{1CB}": "Nj", "\u{1CC}": "nj",
        "\u{1F1}": "DZ", "\u{1F2}": "Dz", "\u{1F3}": "dz",
        "\u{FB00}": "ff", "\u{FB01}": "fi", "\u{FB02}": "fl", "\u{FB03}": "ffi", "\u{FB04}": "ffl", "\u{FB05}": "st", "\u{FB06}": "st"
    ]

    /// The invisible characters KeePass ignores: joiners, direction marks, the Mongolian vowel separator and U+FEFF.
    /// Not every invisible one: it keeps a key with U+200B or a soft hyphen apart.
    private static func isIgnoredInKeys(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x180E, 0x200C...0x200F, 0x202A...0x202E, 0x206A...0x206F, 0xFEFF: true
        default: false
        }
    }
}
