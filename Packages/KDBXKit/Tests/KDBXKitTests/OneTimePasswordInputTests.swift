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
}
