// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import KDBXKit

/// Search in an open vault (LOT-024 part 1, docs/lots/LOT-024-browse-search.md §Search): every term of the query must
/// appear, ignoring case and accents, in a searched field; secrets are never searched.
@Suite("Entry search")
struct EntrySearchTests {
    static func entry(_ fields: [(String, EntryValue)], tags: String = "") -> Entry {
        Entry(uuid: UUID(), tags: tags, fields: fields.map { EntryField(key: $0.0, value: $0.1) })
    }

    /// Throwaway seeds, put together here: a literal one looks like a leaked key to a secret scanner.
    static let uriSeed = ["seed", "of", "the", "uri"].joined().uppercased()
    static let keePassSeed = ["seed", "of", "keepass"].joined().uppercased()
    static let otpURI = "otpauth://totp/x?secret=" + uriSeed

    static let bank = entry([
        ("Title", .plain("Sample Bank")), ("UserName", .plain("élodie")), ("URL", .plain("https://www.example.fr")),
        ("Notes", .plain("Compte joint, agence de Lyon")), ("Password", .protected(SecretBytes(Array("hunter2".utf8)))),
        ("Client number", .plain("40917")), ("PIN", .protected(SecretBytes(Array("8812".utf8)))),
        ("otp", .plain(otpURI)), ("TimeOtp-Secret-Base32", .plain(keePassSeed))
    ], tags: "finance;perso")

    @Test("Each searched field matches: title, user name, URL, notes, tags, plain custom fields")
    func fields() {
        for query in ["bank", "elodie", "example.fr", "lyon", "finance", "perso", "40917"] {
            #expect(EntrySearch(query).matches(Self.bank), "\(query)")
        }
    }

    @Test("Case and accents are ignored, both ways")
    func caseAndAccents() {
        #expect(EntrySearch("BANK").matches(Self.bank))
        #expect(EntrySearch("ÉLODIE").matches(Self.bank))
        #expect(EntrySearch("agénce").matches(Self.bank))
    }

    @Test("Every term must match, each in any field; spaces and newlines split terms")
    func allTerms() {
        #expect(EntrySearch("bank lyon").matches(Self.bank))
        #expect(EntrySearch("  bank \n  finance ").matches(Self.bank))
        #expect(!EntrySearch("bank paris").matches(Self.bank))
    }

    @Test("Tags match one by one: a term never spans the separator between two tags, ';' or ','")
    func tagItems() {
        #expect(!EntrySearch("e;p").matches(Self.bank))
        #expect(!EntrySearch("finance;perso").matches(Self.bank))
        let comma = Self.entry([("Title", .plain("A"))], tags: "alpha, beta")
        #expect(EntrySearch("beta").matches(comma))
        #expect(!EntrySearch("a,").matches(comma))
        #expect(!EntrySearch("alpha,beta").matches(comma))
    }

    @Test("A term never spans two values: the end of one field and the start of the next do not join")
    func valuesApart() {
        let entry = Self.entry([("Title", .plain("abc")), ("UserName", .plain("def"))])
        #expect(!EntrySearch("cd").matches(entry))
        #expect(EntrySearch("bc").matches(entry))
    }

    @Test("The folded text of an entry, built once, answers like the entry itself")
    func foldedText() {
        let text = EntrySearch.Text(Self.bank)
        for query in ["bank", "ÉLODIE", "agénce", "lyon finance", "hunter2", "e;p", "client", "zzz"] {
            #expect(EntrySearch(query).matches(text) == EntrySearch(query).matches(Self.bank), "\(query)")
        }
        #expect(EntrySearch("café").matches(EntrySearch.Text(Self.entry([("Title", .plain("CAFE\u{0301} du coin"))]))),
                "a decomposed accent folds like a precomposed one")
    }

    /// A word without marks and with them: Arabic harakat, Hebrew niqqud, a Thai tone mark, the Devanagari nukta
    /// (decomposed, and the precomposed U+0958 that canonical composition decomposes).
    static let marked: [(String, String)] = [
        ("كتب", "كَتَبَ"), ("שלום", "שָׁלוֹם"), ("กา", "ก่า"), ("कम", "क\u{093C}म"), ("कम", "\u{0958}म")
    ]

    @Test("Nonspacing marks are ignored in every script, both ways, as Foundation's diacritic-insensitive search does")
    func nonspacingMarks() {
        for (plain, marked) in Self.marked {
            #expect(EntrySearch(plain).matches(Self.entry([("Title", .plain(marked))])), "\(plain) in \(marked)")
            #expect(EntrySearch(marked).matches(Self.entry([("Title", .plain(plain))])), "\(marked) in \(plain)")
        }
    }

    @Test("Canonically equivalent text matches: a Hangul syllable and its conjoining jamo")
    func canonicalEquivalence() {
        #expect(EntrySearch("가").matches(Self.entry([("Title", .plain("\u{1100}\u{1161}"))])))
        #expect(EntrySearch("\u{1100}\u{1161}").matches(Self.entry([("Title", .plain("가"))])))
    }

    @Test("History items are never searched: an entry whose only match is in its history is not found")
    func historyNotSearched() {
        var entry = Self.entry([("Title", .plain("Current title"))])
        entry.history = [Self.entry([("Title", .plain("Former title")), ("Notes", .plain("oldnote"))])]
        #expect(!EntrySearch("former").matches(entry))
        #expect(!EntrySearch("oldnote").matches(EntrySearch.Text(entry)))
        #expect(EntrySearch("current").matches(entry))
    }

    @Test("ASCII values take a shortcut that folds exactly as Foundation does, every byte checked")
    func asciiFold() {
        let ascii = String((0..<128).map { Character(Unicode.Scalar(UInt8($0))) })
        var shortcut: [UInt8] = []
        EntrySearch.appendFolded(ascii, to: &shortcut)
        let foundation = ascii.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        #expect(shortcut == Array(foundation.precomposedStringWithCanonicalMapping.utf8))
    }

    @Test("Secrets are never searched: password, protected fields, one-time-password seeds")
    func secrets() {
        for query in ["hunter2", "8812", Self.uriSeed, "otpauth", Self.keePassSeed] {
            #expect(!EntrySearch(query).matches(Self.bank), "\(query)")
        }
        let plainPassword = Self.entry([("Title", .plain("A")), ("Password", .plain("visible-pw"))])
        #expect(!EntrySearch("visible").matches(plainPassword), "a password stored unprotected is still a password")
    }

    @Test("The seed of a one-time code is a secret in every field that can hold it, stored protected or not", arguments: [
        "otp", "TOTP Seed", "TimeOtp-Secret", "TimeOtp-Secret-Hex", "TimeOtp-Secret-Base32", "TimeOtp-Secret-Base64",
        "HmacOtp-Secret", "HmacOtp-Secret-Hex", "HmacOtp-Secret-Base32", "HmacOtp-Secret-Base64"
    ])
    func seedFields(key: String) {
        for value in [EntryValue.plain(Self.keePassSeed), .protected(SecretBytes(Array(Self.keePassSeed.utf8)))] {
            #expect(!EntrySearch(Self.keePassSeed).matches(Self.entry([("Title", .plain("A")), (key, value)])), "\(key)")
        }
    }

    /// Ways a Key URI sits in a plain value (`SEED` stands for it): at the start or not, quoted, after an invisible character,
    /// with an unencoded space in its label, in capitals, encoded once or twice in another URL, in escaped JSON, without its
    /// slashes, and an authenticator's export.
    static let valuesWithASeed = [
        "otpauth://totp/x?secret=SEED", " \notpauth://totp/x?secret=SEED", "OTPAUTH://TOTP/x?secret=SEED",
        "2FA setup:\notpauth://totp/x?secret=SEED\nend",
        "backup otpauth://hotp/x?secret=SEED", "\"otpauth://totp/x?secret=SEED\"", "\u{FEFF}otpauth://totp/x?secret=SEED",
        "\u{200B}otpauth://totp/x?secret=SEED", "otpauth://totp/My shop: me?secret=SEED", "ootpauth://totp/x?secret=SEED",
        "https://example.invalid/qr?chl=otpauth%3A%2F%2Ftotp%2Fx%3Fsecret%3DSEED", "otpauth-migration://offline?data=SEED",
        "otpotpauth://totp/x?secret=SEED", "{\"u\":\"otpauth:\\/\\/totp\\/x?secret=SEED\"}", "otpauth:totp/x?secret=SEED",
        "https://example.invalid/go?to=qr%3Fchl%3Dotpauth%253A%252F%252Ftotp%252Fx%253Fsecret%253DSEED"
    ]

    @Test("A value that holds a Key URI anywhere is a secret, under any field name and as a tag; the other values are still searched",
          arguments: valuesWithASeed)
    func keyURIAnywhere(template: String) {
        let value = template.replacing("SEED", with: Self.uriSeed)
        #expect(value.contains(Self.uriSeed), "the seed is in the value")
        var entries = ["2FA", "URL", "Notes"].map { Self.entry([($0, .plain(value)), ("Title", .plain("Shop"))]) }
        entries.append(Self.entry([("Title", .plain("Shop"))], tags: "one;" + value + ",two"))
        for entry in entries {
            for query in [Self.uriSeed, String(Self.uriSeed.dropFirst(3)), "secret", "otpauth"] {
                #expect(!EntrySearch(query).matches(entry), "\(query)")
            }
            #expect(EntrySearch("shop").matches(entry))
        }
    }

    @Test("A tag separator inside a Key URI does not bring its seed back as a tag of its own")
    func keyURISplitByTags() {
        let entry = Self.entry([("Title", .plain("Shop"))], tags: "otpauth://totp/a;b?secret=" + Self.uriSeed)
        #expect(!EntrySearch(Self.uriSeed).matches(entry))
    }

    @Test("The word alone is no URI: the note is searched")
    func keyURIWord() {
        #expect(EntrySearch("app").matches(Self.entry([("Notes", .plain("otpauth is in the app"))])))
    }

    @Test("A field that only sounds like a one-time password is searched: KeePass defines no TimeOtp-Note")
    func ordinaryFieldBesideACode() {
        #expect(EntrySearch("spare").matches(Self.entry([("TimeOtp-Note", .plain("spare phone"))])))
    }

    @Test("One-time-password fields of the three conventions are recognised; other custom fields are not")
    func oneTimePasswordKeys() {
        for key in ["otp", "TOTP Seed", "TOTP Settings", "TimeOtp-Secret-Base32", "TimeOtp-Period", "HmacOtp-Secret", "HmacOtp-Counter"] {
            #expect(EntryField.isOneTimePassword(key), "\(key)")
        }
        for key in ["Title", "OTP", "TOTP backup codes", "otp2", "Password"] {
            #expect(!EntryField.isOneTimePassword(key), "\(key)")
        }
    }

    @Test("An empty or blank query matches nothing")
    func empty() {
        #expect(EntrySearch("").isEmpty)
        #expect(EntrySearch(" \t\n").isEmpty)
        #expect(!EntrySearch("").matches(Self.bank))
    }

    @Test("A query made only of combining marks is an empty one: it does not list the whole vault (#164)", arguments: [
        "\u{301}", "\u{64E}", "\u{FE0F}", " \u{301}  \u{64E}\u{FE0F}\n"
    ])
    func marksAlone(query: String) {
        #expect(EntrySearch(query).isEmpty)
        #expect(!EntrySearch(query).matches(Self.bank))
    }

    @Test("Marks beside a word are dropped, the word still filters (#164)", arguments: ["\u{301}", "\u{64E}", "\u{FE0F}"])
    func marksAndWord(mark: String) {
        #expect(EntrySearch("\(mark) bank") == EntrySearch("bank"))
        #expect(EntrySearch("bank \(mark)").matches(Self.bank))
        #expect(!EntrySearch("\(mark) paris").matches(Self.bank))
        #expect(!EntrySearch("\(mark) paris").isEmpty)
    }

    @Test("Field names are not searched, only values")
    func keysNotSearched() {
        #expect(!EntrySearch("client").matches(Self.bank))
    }

    @Test("EnableSearching: inherit takes the parent's; true and false set it; the root inherits true")
    func enableSearching() {
        #expect(InheritableSetting.inherit.resolved(parent: true))
        #expect(!InheritableSetting.inherit.resolved(parent: false))
        #expect(InheritableSetting.enabled.resolved(parent: false))
        #expect(!InheritableSetting.disabled.resolved(parent: true))
        #expect(InheritableSetting?.none.resolved(parent: true))
    }
}
