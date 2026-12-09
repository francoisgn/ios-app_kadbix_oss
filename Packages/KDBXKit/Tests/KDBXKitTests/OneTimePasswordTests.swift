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
            let code = OneTimePassword.hotp(
                secret: vector.hex("secret"), counter: UInt64(vector.int("counter")), digits: vector.int("digits"), algorithm: .sha1)
            #expect(code == vector.string("otp"), "\(vector.string("id"))")
        }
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
            let code = OneTimePassword.hotp(
                secret: vector.hex("secret"), counter: step, digits: vector.int("digits"), algorithm: algorithm)
            #expect(code == vector.string("otp"), "\(vector.string("id"))")
        }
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

    @Test("Base32 as people type it: lower case, spaces, missing padding; refused: other characters, impossible lengths")
    func base32Lenient() {
        let foobar = Array("foobar".utf8)
        #expect(Base32.decode("mzxw6ytboi") == foobar)
        #expect(Base32.decode("MZXW 6YTB OI") == foobar)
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
        let hex = "3132333435363738393031323334353637383930"
        let forms: [(String, String)] = [
            ("TimeOtp-Secret", "12345678901234567890"), ("TimeOtp-Secret-Hex", hex),
            ("TimeOtp-Secret-Base32", "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ"), ("TimeOtp-Secret-Base64", "MTIzNDU2Nzg5MDEyMzQ1Njc4OTA=")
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
        let config = try #require(try OTPConfiguration(Self.entry([("HmacOtp-Secret", "12345678901234567890")])))
        #expect(config.kind == .hotp(counter: 0))
        #expect(try config.code(unixTime: 0) == "755224")
        let later = try #require(try OTPConfiguration(Self.entry([("HmacOtp-Secret", "12345678901234567890"), ("HmacOtp-Counter", "9")])))
        #expect(try later.code(unixTime: 0) == "520489")
    }

    @Test("KeePassXC otp URI: totp with its parameters, hotp with its counter")
    func keyURI() throws {
        let secret = "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ"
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
        let seed = ("TOTP Seed", "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ")
        let tuned = try #require(try OTPConfiguration(Self.entry([seed, ("TOTP Settings", "30;8")])))
        #expect(try tuned.code(unixTime: 59) == "94287082")
        let plain = try #require(try OTPConfiguration(Self.entry([seed])))
        #expect(plain.kind == .totp(period: 30))
        #expect(plain.digits == 6)
    }

    @Test("The otp URI wins over KeePass fields, which win over the legacy seed (one documented order)")
    func precedence() throws {
        let entry = Self.entry([
            ("TOTP Seed", "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ"), ("TimeOtp-Secret", "12345678901234567890"), ("TimeOtp-Period", "60"),
            ("otp", "otpauth://totp/a?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ&period=45")
        ])
        #expect(try OTPConfiguration(entry)?.kind == .totp(period: 45))
        let keePass = Self.entry([("TOTP Seed", "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ"), ("TimeOtp-Secret", "1"), ("TimeOtp-Period", "60")])
        #expect(try OTPConfiguration(keePass)?.kind == .totp(period: 60))
    }

    @Test("Malformed values are refused, never turned into a wrong code", arguments: [
        [("TimeOtp-Secret", "a"), ("TimeOtp-Secret-Hex", "61")],
        [("TimeOtp-Secret-Base32", "not base32!")],
        [("TimeOtp-Secret-Hex", "6")],
        [("TimeOtp-Secret-Base64", "@@@")],
        [("TimeOtp-Secret", "")],
        [("TimeOtp-Secret", "a"), ("TimeOtp-Length", "9")],
        [("TimeOtp-Secret", "a"), ("TimeOtp-Length", "5")],
        [("TimeOtp-Secret", "a"), ("TimeOtp-Period", "0")],
        [("TimeOtp-Secret", "a"), ("TimeOtp-Algorithm", "HMAC-MD5")],
        [("TimeOtp-Length", "6")],
        [("HmacOtp-Secret", "a"), ("HmacOtp-Counter", "-1")],
        [("otp", "otpauth://totp/a")],
        [("otp", "otpauth://totp/a?secret=MZXW6&digits=10")],
        [("otp", "otpauth://totp/a?secret=MZXW6YQ&algorithm=MD5")],
        [("otp", "otpauth://motp/a?secret=MZXW6YQ")],
        [("otp", "https://example.com/?secret=MZXW6YQ")],
        [("TOTP Seed", "GEZDGNBV"), ("TOTP Settings", "30;S")],
        [("TOTP Seed", "GEZDGNBV"), ("TOTP Settings", "thirty")]
    ])
    func malformed(fields: [(String, String)]) {
        #expect(throws: OTPError.self) { try OTPConfiguration(Self.entry(fields)) }
    }

    @Test("A configuration never shows its secret in descriptions (AGENTS.md §3.8)")
    func noLeak() throws {
        let config = try #require(try OTPConfiguration(Self.entry([("TimeOtp-Secret", "visible-secret-value")])))
        #expect(!String(describing: config).contains("visible-secret-value"))
        #expect(!String(reflecting: config).contains("visible-secret-value"))
    }
}
