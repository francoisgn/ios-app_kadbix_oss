// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import KDBXKit

/// One-time passwords read from files real writers produced (LOT-017): KeePassXC 2.7.6 (`otp` URI and KeePass-style
/// `TimeOtp-*`, Fixtures/keepassxc-2.7.6/password.expected.xml) and KeePass 2.62 ("KeePass TOTP fields",
/// Fixtures/keepass-2.62/generate.cs.txt). The secret, the Key Uri Format example key, is known: the expected codes were computed
/// apart, with Python's `hmac` (RFC 6238 §4, T0 = 0), at 1111111109 s (an RFC 6238 Appendix B time).
@Suite("One-time passwords on writer fixtures")
struct OTPFixtureTests {
    /// Every entry of `root` that holds a one-time-password field, by title.
    static func otpEntries(_ root: Group) -> [String: Entry] {
        let entries = DatabaseFixtureTests.entries(root).map(\.entry)
            .filter { $0.fields.contains { EntryField.isOneTimePassword($0.key) } }
        return Dictionary(entries.map { ($0.field("Title")?.value.text ?? "", $0) }, uniquingKeysWith: { first, _ in first })
    }

    static func check(_ entry: Entry?, kind: OTPConfiguration.Kind, digits: Int, algorithm: OTPAlgorithm, code: String) throws {
        let entry = try #require(entry)
        let config = try #require(try OTPConfiguration(entry))
        #expect(config.kind == kind)
        #expect(config.digits == digits)
        #expect(config.algorithm == algorithm)
        #expect(try config.code(unixTime: 1_111_111_109) == code)
    }

    @Test("KeePassXC 2.7.6: the otp URI (30 s, 6 digits, SHA-1) and the TimeOtp-* fields (60 s, 8 digits, SHA-256)")
    func keePassXC() throws {
        let database = try Database(payload: DatabaseFixtureTests.kdbx31Payload(), options: .tests())
        let entries = Self.otpEntries(database.root)
        #expect(entries.count == 2)
        try Self.check(entries["Sample login"], kind: .totp(period: 30), digits: 6, algorithm: .sha1, code: "071271")
        try Self.check(entries["KeePass TOTP fields"], kind: .totp(period: 60), digits: 8, algorithm: .sha256, code: "83444909")
    }

    @Test("KeePass 2.62: the same two entries, written by KeePass")
    func keePass() throws {
        let file = try #require(ReferenceFixtureTests.files.first {
            $0.writer == "keepass-2.62" && $0.string("file") == "kdbx40-aeskdf-aes.kdbx"
        })
        let database = try #require(try ReferenceFixtureTests.open(file))
        let entries = Self.otpEntries(database.root)
        #expect(entries.count == 2)
        try Self.check(entries["Sample login"], kind: .totp(period: 30), digits: 6, algorithm: .sha1, code: "071271")
        try Self.check(entries["KeePass TOTP fields"], kind: .totp(period: 60), digits: 8, algorithm: .sha256, code: "83444909")
    }
}
