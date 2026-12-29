// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import KDBXKit

/// One-time-password values as people and writers actually store them (LOT-017 §Behaviour): raw characters in the
/// `otp` label, parameter names in either case, stray white space.
extension OneTimePasswordTests {
    @Test("An otp label with a raw space, as people type it, still reads")
    func rawSpaceLabel() throws {
        let config = try #require(try OTPConfiguration(Self.entry([
            ("otp", "otpauth://totp/Example:alice smith?secret=\(Seed.base32)&digits=8")
        ])))
        #expect(try config.code(unixTime: 59) == "94287082")
    }

    @Test("An otp label with a raw '#', which would otherwise start a fragment and swallow the parameters")
    func rawHashLabel() throws {
        let config = try #require(try OTPConfiguration(Self.entry([
            ("otp", "otpauth://totp/Team #2:alice?secret=\(Seed.base32)&digits=8")
        ])))
        #expect(try config.code(unixTime: 59) == "94287082")
    }

    @Test("Parameter names in either case: SECRET, DIGITS, PERIOD, ALGORITHM (the Key Uri Format writes them lower-case)")
    func upperCaseParameters() throws {
        let config = try #require(try OTPConfiguration(Self.entry([
            ("otp", "otpauth://totp/a?SECRET=\(Seed.base32)&DIGITS=8&PERIOD=60&ALGORITHM=SHA256")
        ])))
        #expect(config.kind == .totp(period: 60))
        #expect(config.digits == 8)
        #expect(config.algorithm == .sha256)
    }

    @Test("TimeOtp-Algorithm is trimmed like the numbers")
    func trimmedAlgorithm() throws {
        let config = try #require(try OTPConfiguration(Self.entry([("TimeOtp-Secret", "a"), ("TimeOtp-Algorithm", " HMAC-SHA-256 ")])))
        #expect(config.algorithm == .sha256)
    }

    @Test("A legacy seed with a trailing line break or a tab reads, like the otp field")
    func legacyWhiteSpace() throws {
        let config = try #require(try OTPConfiguration(Self.entry([
            ("TOTP Seed", "\(Seed.base32Half)\t\(Seed.base32Half)\n"), ("TOTP Settings", "30;8")
        ])))
        #expect(try config.code(unixTime: 59) == "94287082")
    }

    @Test("A line break around a KeePass length, period, algorithm or counter, or a legacy setting, is trimmed like a space")
    func lineBreaksAroundSettings() throws {
        let totp = try #require(try OTPConfiguration(Self.entry([
            ("TimeOtp-Secret", Seed.ascii), ("TimeOtp-Length", "8\n"), ("TimeOtp-Period", "\r\n60"),
            ("TimeOtp-Algorithm", "HMAC-SHA-256\n")
        ])))
        #expect(totp.kind == .totp(period: 60))
        #expect(totp.digits == 8)
        #expect(totp.algorithm == .sha256)
        let hotp = try #require(try OTPConfiguration(Self.entry([("HmacOtp-Secret", Seed.ascii), ("HmacOtp-Counter", "9\n")])))
        #expect(hotp.kind == .hotp(counter: 9))
        let legacy = try #require(try OTPConfiguration(Self.entry([("TOTP Seed", Seed.base32), ("TOTP Settings", "30;8\n")])))
        #expect(legacy.digits == 8)
        #expect(throws: OTPError.unsupportedFormat, "Steam, with a line break: still named as such") {
            try OTPConfiguration(Self.entry([("TOTP Seed", Seed.short), ("TOTP Settings", "30;S\n")]))
        }
    }

    @Test("A field or a URI parameter stored twice with different values: no source says which counts, so no code")
    func repeatedFields() throws {
        let uri = "otpauth://totp/a?secret=\(Seed.base32)"
        let refused: [[(String, String)]] = [
            [("TimeOtp-Secret-Base32", Seed.base32), ("TimeOtp-Secret-Base32", Seed.short)],
            [("TimeOtp-Secret", Seed.ascii), ("TimeOtp-Period", "30"), ("TimeOtp-Period", "60")],
            [("HmacOtp-Secret", Seed.ascii), ("HmacOtp-Counter", "1"), ("HmacOtp-Counter", "2")],
            [("TOTP Seed", Seed.base32), ("TOTP Seed", Seed.short)],
            [("otp", uri), ("otp", uri + "&digits=8")],
            [("otp", uri + "&secret=\(Seed.short)")], [("otp", uri + "&period=30&PERIOD=60")]
        ]
        for fields in refused {
            #expect(throws: OTPError.ambiguousSecret, "\(fields.map(\.0))") { try OTPConfiguration(Self.entry(fields)) }
        }
        let read: [[(String, String)]] = [
            [("TimeOtp-Secret", Seed.ascii), ("TimeOtp-Secret", Seed.ascii), ("TimeOtp-Length", "8")],
            [("otp", uri + "&digits=8&issuer=a&issuer=b")],
            [("otp", uri + "&digits=8"), ("TOTP Seed", Seed.short), ("TOTP Seed", Seed.base32)]
        ]
        for fields in read {
            let config = try #require(try OTPConfiguration(Self.entry(fields)), "\(fields.map(\.0))")
            #expect(try config.code(unixTime: 59) == "94287082", "the same value twice, or a repeat that is not used")
        }
    }

    @Test("A field whose protected bytes are not text is refused, never read as absent or replaced by a default")
    func notText() throws {
        let binary = EntryValue.protected(SecretBytes([0xFF, 0xFE]))
        func entry(_ fields: [(String, EntryValue)]) -> Entry {
            Entry(fields: fields.map { EntryField(key: $0.0, value: $0.1) })
        }
        #expect(throws: OTPError.unsupportedFormat) { try OTPConfiguration(entry([("otp", binary)])) }
        let other = try OTPConfiguration(entry([("otp", binary), ("TimeOtp-Secret", .plain(Seed.ascii))]))
        #expect(other?.kind == .totp(period: 30), "an unreadable otp gives way to the other convention, as before")
        #expect(throws: OTPError.invalidSecret) { try OTPConfiguration(entry([("TimeOtp-Secret", binary)])) }
        #expect(throws: OTPError.invalidSecret) { try OTPConfiguration(entry([("TOTP Seed", binary)])) }
        for key in ["TimeOtp-Period", "TimeOtp-Length", "TimeOtp-Algorithm"] {
            #expect(throws: OTPError.unsupportedFormat, "\(key)") {
                try OTPConfiguration(entry([("TimeOtp-Secret", .plain(Seed.ascii)), (key, binary)]))
            }
        }
        #expect(throws: OTPError.unsupportedFormat) {
            try OTPConfiguration(entry([("TOTP Seed", .plain(Seed.base32)), ("TOTP Settings", binary)]))
        }
    }

    @Test("A blank otp beside another otp counts as a repeat, in either order; blank ones only count as none")
    func blankRepeatedOTP() throws {
        let uri = "otpauth://totp/a?secret=\(Seed.base32)&digits=8"
        for fields in [[("otp", " "), ("otp", uri)], [("otp", uri), ("otp", " ")],
                       [("otp", ""), ("otp", uri), ("TOTP Seed", Seed.short)]] {
            #expect(throws: OTPError.ambiguousSecret, "\(fields.map(\.0))") { try OTPConfiguration(Self.entry(fields)) }
        }
        #expect(try OTPConfiguration(Self.entry([("otp", " "), ("otp", "\n")])) == nil)
        let legacy = try OTPConfiguration(Self.entry([("otp", " "), ("otp", ""), ("TOTP Seed", Seed.base32)]))
        #expect(legacy?.kind == .totp(period: 30), "blank ones give way to the other convention")
    }

    @Test("A TimeOtp-* or HmacOtp-* field Kadbix does not read changes nothing, repeated or not text")
    func unreadNamesIgnored() throws {
        let binary = EntryValue.protected(SecretBytes([0xFF, 0xFE]))
        for (prefix, code) in [("TimeOtp-", "287082"), ("HmacOtp-", "755224")] {
            let secret = EntryField(key: prefix + "Secret", value: .plain(Seed.ascii))
            let repeated = ["a", "b"].map { EntryField(key: prefix + "Note", value: .plain($0)) }
            for extra in [repeated, [EntryField(key: prefix + "Note", value: binary)]] {
                let config = try #require(try OTPConfiguration(Entry(fields: [secret] + extra)))
                #expect(try config.code(unixTime: 59) == code, "\(prefix)")
            }
        }
        #expect(throws: OTPError.ambiguousSecret, "a name Kadbix reads is still checked") {
            try OTPConfiguration(Self.entry([("TimeOtp-Secret", Seed.ascii), ("TimeOtp-Algorithm", "HMAC-SHA-1"),
                                             ("TimeOtp-Algorithm", "HMAC-SHA-256")]))
        }
    }
}
