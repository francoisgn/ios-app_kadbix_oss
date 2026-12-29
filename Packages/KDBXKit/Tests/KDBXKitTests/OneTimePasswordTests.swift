// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import KDBXKit

/// One-time passwords (LOT-017, docs/lots/LOT-017-otp.md): HOTP (RFC 4226), TOTP (RFC 6238), Base32 (RFC 4648), and
/// the three ways entries store them (docs/specs/KDBX-NOTES.md G11). Expected values: Fixtures/vectors/otp.json.
@Suite("One-time passwords")
struct OneTimePasswordTests {
    static let vectors = TestVectors.load("otp")

    static func group(_ name: String) -> [TestVector] { vectors.filter { $0.string("group") == name } }

    static func entry(_ fields: [(String, String)], protected: Set<String> = []) -> Entry {
        Entry(uuid: UUID(), fields: fields.map { key, value in
            EntryField(key: key, value: protected.contains(key) ? .protected(SecretBytes(Array(value.utf8))) : .plain(value))
        })
    }

    static func algorithm(_ name: String) -> OTPAlgorithm? {
        switch name {
        case "SHA1": .sha1
        case "SHA256": .sha256
        case "SHA512": .sha512
        default: nil
        }
    }

    // MARK: Algorithms

    @Test("HOTP: RFC 4226 Appendix D, counts 0 to 9")
    func hotpVectors() throws {
        let hotp = Self.group("hotp")
        #expect(hotp.count == 10)
        for vector in hotp {
            let code = try OneTimePassword.hotp(
                secret: vector.hex("secret"), counter: UInt64(vector.int("counter")), digits: vector.int("digits"), algorithm: .sha1)
            #expect(code == vector.string("otp"), "\(vector.string("id"))")
        }
    }

    @Test("HOTP with counters at and above 2^32, the 64-bit steps RFC 6238 §4.2 requires (codes from Python's hmac)")
    func wideCounters() throws {
        let wide = Self.group("hotp64")
        #expect(wide.count == 4)
        for vector in wide {
            let counter = try #require(UInt64(vector.string("counter")))
            let code = try OneTimePassword.hotp(secret: vector.hex("secret"), counter: counter, digits: 6, algorithm: .sha1)
            #expect(code == vector.string("otp"), "\(vector.string("id"))")
        }
        let entry = Self.entry([("HmacOtp-Secret", Seed.ascii), ("HmacOtp-Counter", "4294967297")])
        #expect(try OTPConfiguration(entry)?.code(unixTime: 0) == "108930")
    }

    @Test("TOTP: RFC 6238 Appendix B, SHA-1, SHA-256 and SHA-512, 8 digits, time steps past 2038")
    func totpVectors() throws {
        let totp = Self.group("totp")
        #expect(totp.count == 18)
        for vector in totp {
            let time = try #require(Int64(vector.string("time")))
            let step = try #require(OneTimePassword.timeStep(unixTime: time, period: vector.int("period")))
            #expect(step == UInt64(vector.string("step"), radix: 16), "\(vector.string("id"))")
            let algorithm = try #require(Self.algorithm(vector.string("algorithm")))
            let code = try OneTimePassword.hotp(
                secret: vector.hex("secret"), counter: step, digits: vector.int("digits"), algorithm: algorithm)
            #expect(code == vector.string("otp"), "\(vector.string("id"))")
        }
    }

    @Test("HOTP refuses digits outside 6...8 instead of overflowing the reduction", arguments: [-1, 0, 5, 9, 10, 19, Int.max])
    func hotpDigits(digits: Int) {
        #expect(throws: OTPError.invalidDigits) {
            try OneTimePassword.hotp(secret: [1, 2, 3], counter: 0, digits: digits, algorithm: .sha1)
        }
    }

    @Test("A date that is not finite or beyond 64-bit seconds has no code; dates before 1970 neither")
    func invalidDates() throws {
        let config = try #require(try OTPConfiguration(Self.entry([("TimeOtp-Secret", Seed.ascii)])))
        for seconds in [Double.nan, .infinity, -.infinity, 1e19, -1e19, -1] {
            #expect(throws: OTPError.invalidTime) { try config.code(at: Date(timeIntervalSince1970: seconds)) }
        }
        #expect(try config.code(at: Date(timeIntervalSince1970: 59.9)) == "287082")
    }

    @Test("Time steps: none before 1970 or with a period below one second; seconds left in the step")
    func timeSteps() {
        #expect(OneTimePassword.timeStep(unixTime: -1, period: 30) == nil)
        #expect(OneTimePassword.timeStep(unixTime: 100, period: 0) == nil)
        #expect(OneTimePassword.timeStep(unixTime: 59, period: 30) == 1)
        #expect(OneTimePassword.secondsRemaining(unixTime: 59, period: 30) == 1)
        #expect(OneTimePassword.secondsRemaining(unixTime: 60, period: 30) == 30)
    }

    @Test("Base32: RFC 4648 §10 and the Key Uri Format example")
    func base32Vectors() {
        let base32 = Self.group("base32")
        #expect(base32.count == 8)
        for vector in base32 {
            #expect(Base32.decode(vector.string("encoded")) == vector.hex("plain"), "\(vector.string("id"))")
        }
    }

    @Test("Base32 as people type it: lower case, white space, missing padding; refused: other characters, impossible lengths")
    func base32Lenient() {
        let foobar = Array("foobar".utf8)
        #expect(Base32.decode("mzxw6ytboi") == foobar)
        #expect(Base32.decode("MZXW 6YTB OI") == foobar)
        #expect(Base32.decode("MZXW\t6YTB\nOI\r\n") == foobar, "tabs and line breaks, as pasted")
        #expect(Base32.decode("MZXW6YTB1I") == nil, "1 is not in the alphabet")
        #expect(Base32.decode("MZXW6YTBO") == nil, "9 characters: no whole byte count")
        #expect(Base32.decode("MZ=XW6") == nil, "padding only at the end")
    }

    // MARK: Entries

    @Test("No one-time-password field: no configuration")
    func none() throws {
        #expect(try OTPConfiguration(Self.entry([("Title", "A"), ("Password", "x")])) == nil)
    }

    @Test("KeePass TimeOtp-*: secret in each encoding, length, period, algorithm")
    func keePassTOTP() throws {
        let hex = Seed.hex
        let forms: [(String, String)] = [
            ("TimeOtp-Secret", Seed.ascii), ("TimeOtp-Secret-Hex", hex),
            ("TimeOtp-Secret-Base32", Seed.base32), ("TimeOtp-Secret-Base64", Seed.base64)
        ]
        for form in forms {
            let config = try #require(try OTPConfiguration(Self.entry([form, ("TimeOtp-Length", "8")])), "\(form.0)")
            #expect(config.kind == .totp(period: 30))
            #expect(try config.code(unixTime: 59) == "94287082", "\(form.0)")
        }
        let tuned = try #require(try OTPConfiguration(Self.entry([
            ("TimeOtp-Secret-Hex", hex), ("TimeOtp-Period", "60"), ("TimeOtp-Algorithm", "HMAC-SHA-256")
        ])))
        #expect(tuned.kind == .totp(period: 60))
        #expect(tuned.digits == 6)
        #expect(tuned.algorithm == .sha256)
    }

    @Test("KeePass HmacOtp-*: secret and counter (default 0)")
    func keePassHOTP() throws {
        let config = try #require(try OTPConfiguration(Self.entry([("HmacOtp-Secret", Seed.ascii)])))
        #expect(config.kind == .hotp(counter: 0))
        #expect(try config.code(unixTime: 0) == "755224")
        let later = try #require(try OTPConfiguration(Self.entry([("HmacOtp-Secret", Seed.ascii), ("HmacOtp-Counter", "9")])))
        #expect(try later.code(unixTime: 0) == "520489")
    }

    @Test("KeePassXC otp URI: totp with its parameters, hotp with its counter")
    func keyURI() throws {
        let secret = Seed.base32
        let totp = try #require(try OTPConfiguration(Self.entry(
            [("otp", "otpauth://totp/Example:alice@example.com?secret=\(secret)&issuer=Example&digits=8&period=30&algorithm=SHA1")],
            protected: ["otp"])))
        #expect(try totp.code(unixTime: 59) == "94287082")
        let defaults = try #require(try OTPConfiguration(Self.entry([("otp", "otpauth://totp/a?secret=\(secret.lowercased())")])))
        #expect(defaults.kind == .totp(period: 30))
        #expect(defaults.digits == 6)
        #expect(defaults.algorithm == .sha1)
        let hotp = try #require(try OTPConfiguration(Self.entry([("otp", "otpauth://hotp/a?secret=\(secret)&counter=1")])))
        #expect(try hotp.code(unixTime: 0) == "287082")
    }

    @Test("Legacy TOTP Seed with TOTP Settings \"period;digits\", or the defaults")
    func legacy() throws {
        let seed = ("TOTP Seed", Seed.base32)
        let tuned = try #require(try OTPConfiguration(Self.entry([seed, ("TOTP Settings", "30;8")])))
        #expect(try tuned.code(unixTime: 59) == "94287082")
        let plain = try #require(try OTPConfiguration(Self.entry([seed])))
        #expect(plain.kind == .totp(period: 30))
        #expect(plain.digits == 6)
    }

    @Test("The one-time-password keys: one list, `EntryField.isOneTimePassword`, and which of them hold the secret")
    func keys() {
        let secrets = [
            "otp", "TOTP Seed", "TimeOtp-Secret", "TimeOtp-Secret-Hex", "TimeOtp-Secret-Base32", "TimeOtp-Secret-Base64",
            "HmacOtp-Secret", "HmacOtp-Secret-Hex", "HmacOtp-Secret-Base32", "HmacOtp-Secret-Base64"
        ]
        let settings = ["TOTP Settings", "TimeOtp-Length", "TimeOtp-Period", "TimeOtp-Algorithm", "HmacOtp-Counter"]
        for key in secrets + settings {
            #expect(EntryField.isOneTimePassword(key), "\(key)")
            #expect(EntryField.isOneTimePasswordSecret(key) == secrets.contains(key), "\(key)")
        }
        for key in ["Title", "OTP", "TOTP backup codes", "otp2", "Password"] {
            #expect(!EntryField.isOneTimePassword(key), "\(key)")
            #expect(!EntryField.isOneTimePasswordSecret(key), "\(key)")
        }
    }

    @Test("TOTP Settings without a seed: a one-time-password field with no secret")
    func settingsAlone() {
        #expect(throws: OTPError.missingSecret) { try OTPConfiguration(Self.entry([("TOTP Settings", "30;6")])) }
    }

    @Test("An otp field that is blank or not a supported URI falls through to the entry's other convention")
    func fallback() throws {
        let timeOtp = ("TimeOtp-Secret", Seed.ascii)
        for otp in [
            "", "  ", "not a uri", "otpauth://motp/a?secret=\(Seed.foo)", "otpauth://totp/a?secret=\(Seed.foo)&encoder=steam",
            "otpauth://yaotp/a", "otpauth://motp/a?secret=0189"
        ] {
            let config = try #require(try OTPConfiguration(Self.entry([("otp", otp), timeOtp, ("TimeOtp-Length", "8")])), "\(otp)")
            #expect(try config.code(unixTime: 59) == "94287082", "\(otp)")
        }
        let hmac = try #require(try OTPConfiguration(Self.entry([("otp", "x"), ("HmacOtp-Secret", Seed.ascii)])))
        #expect(hmac.kind == .hotp(counter: 0))
        let legacy = try #require(try OTPConfiguration(Self.entry([("otp", "x"), ("TOTP Seed", Seed.base32)])))
        #expect(legacy.kind == .totp(period: 30))
        #expect(try OTPConfiguration(Self.entry([("otp", " ")])) == nil, "a blank otp field alone: no configuration")
        #expect(throws: OTPError.unsupportedFormat) { try OTPConfiguration(Self.entry([("otp", "x")])) }
        #expect(throws: OTPError.missingSecret, "malformed inside a supported URI: no fall-through") {
            try OTPConfiguration(Self.entry([("otp", "otpauth://totp/a"), timeOtp]))
        }
    }

    @Test("The otp URI wins over KeePass fields, which win over the legacy seed (one documented order)")
    func precedence() throws {
        let entry = Self.entry([
            ("TOTP Seed", Seed.base32), ("TimeOtp-Secret", Seed.ascii), ("TimeOtp-Period", "60"),
            ("otp", "otpauth://totp/a?secret=\(Seed.base32)&period=45")
        ])
        #expect(try OTPConfiguration(entry)?.kind == .totp(period: 45))
        let keePass = Self.entry([("TOTP Seed", Seed.base32), ("TimeOtp-Secret", "1"), ("TimeOtp-Period", "60")])
        #expect(try OTPConfiguration(keePass)?.kind == .totp(period: 60))
        let timeOverHmac = Self.entry([("HmacOtp-Secret", "1"), ("TimeOtp-Secret", "1"), ("TimeOtp-Period", "60")])
        #expect(try OTPConfiguration(timeOverHmac)?.kind == .totp(period: 60))
        let hmacOverLegacy = Self.entry([
            ("TOTP Seed", Seed.base32), ("HmacOtp-Secret", "1"), ("HmacOtp-Counter", "4")
        ])
        #expect(try OTPConfiguration(hmacOverLegacy)?.kind == .hotp(counter: 4))
    }

    /// A malformed entry and the refusal it must give.
    struct Malformed: Sendable, CustomTestStringConvertible {
        let fields: [(String, String)]
        let error: OTPError
        var testDescription: String { "\(fields.map(\.0)) → \(error)" }
    }

    @Test("Malformed values are refused with their own error, never turned into a wrong code", arguments: [
        Malformed(fields: [("TimeOtp-Secret", "a"), ("TimeOtp-Secret-Hex", "61")], error: .ambiguousSecret),
        Malformed(fields: [("TimeOtp-Secret-Base32", "not base32!")], error: .invalidSecret),
        Malformed(fields: [("TimeOtp-Secret-Hex", "6")], error: .invalidSecret),
        Malformed(fields: [("TimeOtp-Secret-Base64", "@@@")], error: .invalidSecret),
        Malformed(fields: [("TimeOtp-Secret", "")], error: .invalidSecret),
        Malformed(fields: [("TimeOtp-Secret", "a"), ("TimeOtp-Length", "9")], error: .invalidDigits),
        Malformed(fields: [("TimeOtp-Secret", "a"), ("TimeOtp-Length", "5")], error: .invalidDigits),
        Malformed(fields: [("TimeOtp-Secret", "a"), ("TimeOtp-Period", "0")], error: .invalidPeriod),
        Malformed(fields: [("TimeOtp-Secret", "a"), ("TimeOtp-Algorithm", "HMAC-MD5")], error: .unsupportedAlgorithm),
        Malformed(fields: [("TimeOtp-Length", "6")], error: .missingSecret),
        Malformed(fields: [("HmacOtp-Secret", "a"), ("HmacOtp-Counter", "-1")], error: .invalidCounter),
        Malformed(fields: [("otp", "otpauth://totp/a")], error: .missingSecret),
        Malformed(fields: [("otp", "otpauth://totp/a?secret=\(Seed.fooShort)&digits=10")], error: .invalidDigits),
        Malformed(fields: [("otp", "otpauth://totp/a?secret=\(Seed.foo)&algorithm=MD5")], error: .unsupportedAlgorithm),
        Malformed(fields: [("otp", "otpauth://motp/a?secret=\(Seed.foo)")], error: .unsupportedFormat),
        Malformed(fields: [("otp", "otpauth://yaotp/a")], error: .unsupportedFormat),
        Malformed(fields: [("otp", "otpauth://motp/a?secret=0189")], error: .unsupportedFormat),
        Malformed(fields: [("otp", "otpauth://hotp/a?secret=\(Seed.foo)")], error: .invalidCounter),
        Malformed(fields: [("otp", "https://example.com/?secret=\(Seed.foo)")], error: .unsupportedFormat),
        Malformed(fields: [("otp", "otpauth://totp/a?secret=\(Seed.foo)&encoder=steam")], error: .unsupportedFormat),
        Malformed(fields: [("TOTP Seed", Seed.short), ("TOTP Settings", "30;S")], error: .unsupportedFormat),
        Malformed(fields: [("TOTP Seed", Seed.short), ("TOTP Settings", "30;x")], error: .invalidDigits),
        Malformed(fields: [("TOTP Seed", Seed.short), ("TOTP Settings", "thirty")], error: .unsupportedFormat)
    ])
    func malformed(_ malformed: Malformed) {
        #expect(throws: malformed.error) { try OTPConfiguration(Self.entry(malformed.fields)) }
    }

    @Test("A configuration never shows its secret in descriptions (AGENTS.md §3.8)")
    func noLeak() throws {
        #expect(!Seed.marker.isEmpty, "Fixtures/vectors/otp.json test-values loaded")
        let config = try #require(try OTPConfiguration(Self.entry([("TimeOtp-Secret", Seed.marker)])))
        #expect(!String(describing: config).contains(Seed.marker))
        #expect(!String(reflecting: config).contains(Seed.marker))
    }
}

/// The secret-looking values the entry tests use, kept as data (docs/DECISIONS.md `tests.vectors`, gitleaks):
/// record `test-values` of Fixtures/vectors/otp.json. Empty when the file is missing, which fails the tests.
enum Seed {
    static let values = TestVectors.load("otp").first { $0.string("id") == "test-values" }
    static func value(_ key: String) -> String { values?.string(key) ?? "" }

    /// RFC 4226 Appendix D's secret, ASCII.
    static let ascii = value("ascii")
    /// The same secret in hex, Base32 and Base64.
    static let hex = value("hex")
    static let base32 = value("base32")
    static let base64 = value("base64")
    /// The first half of `base32`, and its first 8 characters.
    static let base32Half = value("base32Half")
    static let short = value("short")
    /// RFC 4648 §10's "foo" and "fo", unpadded.
    static let foo = value("foo")
    static let fooShort = value("fo")
    /// A secret no description may show.
    static let marker = value("marker")
}
