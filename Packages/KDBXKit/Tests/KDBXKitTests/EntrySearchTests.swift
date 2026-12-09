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

    static let bank = entry([
        ("Title", .plain("Banque Populaire")), ("UserName", .plain("françois")), ("URL", .plain("https://www.example.fr")),
        ("Notes", .plain("Compte joint, agence de Lyon")), ("Password", .protected(SecretBytes(Array("hunter2".utf8)))),
        ("Client number", .plain("40917")), ("PIN", .protected(SecretBytes(Array("8812".utf8)))),
        ("otp", .plain("otpauth://totp/x?secret=JBSWY3DPEHPK3PXP")), ("TimeOtp-Secret-Base32", .plain("GEZDGNBVGY3TQOJQ"))
    ], tags: "finance;perso")

    @Test("Each searched field matches: title, user name, URL, notes, tags, plain custom fields")
    func fields() {
        for query in ["banque", "francois", "example.fr", "lyon", "finance", "perso", "40917"] {
            #expect(EntrySearch(query).matches(Self.bank), "\(query)")
        }
    }

    @Test("Case and accents are ignored, both ways")
    func caseAndAccents() {
        #expect(EntrySearch("BANQUE").matches(Self.bank))
        #expect(EntrySearch("FRANÇOIS").matches(Self.bank))
        #expect(EntrySearch("agénce").matches(Self.bank))
    }

    @Test("Every term must match, each in any field; spaces and newlines split terms")
    func allTerms() {
        #expect(EntrySearch("banque lyon").matches(Self.bank))
        #expect(EntrySearch("  banque \n  finance ").matches(Self.bank))
        #expect(!EntrySearch("banque paris").matches(Self.bank))
    }

    @Test("Secrets are never searched: password, protected fields, one-time-password seeds")
    func secrets() {
        for query in ["hunter2", "8812", "JBSWY3DPEHPK3PXP", "otpauth", "GEZDGNBVGY3TQOJQ"] {
            #expect(!EntrySearch(query).matches(Self.bank), "\(query)")
        }
        let plainPassword = Self.entry([("Title", .plain("A")), ("Password", .plain("visible-pw"))])
        #expect(!EntrySearch("visible").matches(plainPassword), "a password stored unprotected is still a password")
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
