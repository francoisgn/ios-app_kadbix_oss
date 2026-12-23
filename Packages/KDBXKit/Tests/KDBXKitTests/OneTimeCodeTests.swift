// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import KDBXKit

/// What an entry's screen shows of its one-time password (LOT-025 part 2, #34). The date is given, never read: no test
/// waits. Expected codes: RFC 6238 Appendix B and RFC 4226 Appendix D, in Fixtures/vectors/otp.json.
@Suite("One-time code on the entry screen")
struct OneTimeCodeTests {
    static func at(_ seconds: Double) -> Date { Date(timeIntervalSince1970: seconds) }

    static func current(_ fields: [(String, String)], at date: Date) throws -> OneTimeCode.Current {
        let code = try #require(OneTimeCode(OneTimePasswordTests.entry(fields)))
        guard case .code(let current) = code.display(at: date) else {
            Issue.record("no code: \(code.display(at: date))")
            throw OTPError.missingSecret
        }
        return current
    }

    @Test("The RFC 6238 vectors, read from an entry, give the code, its step and the time left at their time")
    func rfcVectors() throws {
        let vectors = OneTimePasswordTests.group("totp")
        #expect(vectors.count == 18)
        for vector in vectors {
            let seconds = try #require(Double(vector.string("time")))
            let current = try Self.current([
                ("TimeOtp-Secret-Hex", vector.string("secret")), ("TimeOtp-Length", vector.string("digits")),
                ("TimeOtp-Period", vector.string("period")),
                ("TimeOtp-Algorithm", vector.string("algorithm").replacingOccurrences(of: "SHA", with: "HMAC-SHA-"))
            ], at: Self.at(seconds))
            #expect(current.digits == vector.string("otp"), "\(vector.string("id"))")
            #expect(current.step == UInt64(vector.string("step"), radix: 16))
            #expect(current.period == 30)
            #expect(current.secondsRemaining == 30 - Int(seconds) % 30)
        }
    }

    @Test("Every convention gives the same row: the otp URI, TimeOtp-*, the legacy TOTP Seed")
    func conventions() throws {
        let entries: [[(String, String)]] = [
            [("otp", "otpauth://totp/a?secret=\(Seed.base32)&digits=8")],
            [("TimeOtp-Secret", Seed.ascii), ("TimeOtp-Length", "8")],
            [("TOTP Seed", Seed.base32), ("TOTP Settings", "30;8")]
        ]
        for fields in entries {
            let current = try Self.current(fields, at: Self.at(59))
            #expect(current.digits == "94287082", "\(fields[0].0)")
            #expect(current.secondsRemaining == 1)
        }
    }

    @Test("The code changes at the period, not a moment before: 59.999 s and 60 s")
    func changesAtPeriod() throws {
        let fields = [("TimeOtp-Secret", Seed.ascii)]
        // RFC 4226 Appendix D, counts 1 and 2: TOTP's steps 1 and 2 (RFC 6238 §4.2).
        let before = try Self.current(fields, at: Self.at(59.999))
        #expect(before.digits == "287082")
        #expect(before.secondsRemaining == 1)
        let after = try Self.current(fields, at: Self.at(60))
        #expect(after.digits == "359152")
        #expect(after.secondsRemaining == 30)
        #expect(after.step == before.step + 1)
    }

    @Test("Another period: 60 s counts down from 60")
    func longPeriod() throws {
        let fields = [("TimeOtp-Secret", Seed.ascii), ("TimeOtp-Period", "60")]
        #expect(try Self.current(fields, at: Self.at(60)).secondsRemaining == 60)
        #expect(try Self.current(fields, at: Self.at(119)).secondsRemaining == 1)
        #expect(try Self.current(fields, at: Self.at(119)).digits == Self.current(fields, at: Self.at(60)).digits)
    }

    @Test("The ring is full at the start of a period and never empty while the code is valid")
    func ring() throws {
        let fields = [("TimeOtp-Secret", Seed.ascii)]
        #expect(try Self.current(fields, at: Self.at(30)).fractionRemaining == 1)
        #expect(try Self.current(fields, at: Self.at(45)).fractionRemaining == 0.5)
        #expect(try Self.current(fields, at: Self.at(59)).fractionRemaining == 1.0 / 30)
    }

    @Test("Digits in groups: 3 + 3, 3 + 4, 4 + 4; spoken one by one; the copied code has no space",
          arguments: [(6, "287 082", "2 8 7 0 8 2"), (7, "428 7082", "4 2 8 7 0 8 2"), (8, "9428 7082", "9 4 2 8 7 0 8 2")])
    func grouping(digits: Int, grouped: String, spoken: String) throws {
        let current = try Self.current([("TimeOtp-Secret", Seed.ascii), ("TimeOtp-Length", "\(digits)")], at: Self.at(59))
        #expect(current.grouped == grouped)
        #expect(current.spoken == spoken)
        #expect(current.digits == grouped.replacingOccurrences(of: " ", with: ""))
    }

    @Test("HOTP: no code, whatever the counter: the next one changes the vault")
    func counterBased() throws {
        let entries: [[(String, String)]] = [
            [("HmacOtp-Secret", Seed.ascii), ("HmacOtp-Counter", "9")], [("HmacOtp-Secret", Seed.ascii)],
            [("otp", "otpauth://hotp/a?secret=\(Seed.base32)&counter=9")]
        ]
        for fields in entries {
            let code = try #require(OneTimeCode(OneTimePasswordTests.entry(fields)))
            #expect(code.display(at: Self.at(59)) == .counterBased, "\(fields[0].0)")
        }
    }

    @Test("A malformed or ambiguous value: its reason, never a code")
    func unavailable() throws {
        let entries: [([(String, String)], OTPError)] = [
            ([("TOTP Settings", "30;6")], .missingSecret),
            ([("TimeOtp-Secret", Seed.ascii), ("TimeOtp-Secret-Base32", Seed.base32)], .ambiguousSecret),
            ([("TOTP Seed", "not base 32!")], .invalidSecret),
            ([("TimeOtp-Secret", Seed.ascii), ("TimeOtp-Length", "9")], .invalidDigits),
            ([("TimeOtp-Secret", Seed.ascii), ("TimeOtp-Period", "0")], .invalidPeriod),
            ([("HmacOtp-Secret", Seed.ascii), ("HmacOtp-Counter", "x")], .invalidCounter),
            ([("TimeOtp-Secret", Seed.ascii), ("TimeOtp-Algorithm", "MD5")], .unsupportedAlgorithm),
            ([("otp", "https://example.invalid")], .unsupportedFormat)
        ]
        for (fields, error) in entries {
            let code = try #require(OneTimeCode(OneTimePasswordTests.entry(fields)))
            #expect(code.display(at: Self.at(59)) == .unavailable(error), "\(fields.map(\.0))")
        }
        let valid = try #require(OneTimeCode(OneTimePasswordTests.entry([("TimeOtp-Secret", Seed.ascii)])))
        #expect(valid.display(at: Self.at(-1)) == .unavailable(.invalidTime), "a device clock before 1970")
        #expect(valid.display(at: Date(timeIntervalSince1970: .infinity)) == .unavailable(.invalidTime))
    }

    @Test("No row for an entry without a one-time password, nor for a blank otp field")
    func noRow() {
        #expect(OneTimeCode(OneTimePasswordTests.entry([("Title", "a"), ("TOTP backup codes", "1")])) == nil)
        #expect(OneTimeCode(OneTimePasswordTests.entry([("otp", " \n")])) == nil)
    }

    @Test("Neither the seed nor the code in descriptions or dumps")
    func noLeak() throws {
        let code = try #require(OneTimeCode(OneTimePasswordTests.entry([("TimeOtp-Secret", Seed.marker)])))
        let display = code.display(at: Self.at(59))
        guard case .code(let current) = display else { return #expect(Bool(false), "a code") }
        var dumped = ""
        dump(code, to: &dumped)
        dump(display, to: &dumped)
        for text in ["\(code)", String(reflecting: code), "\(display)", String(reflecting: display), dumped] {
            #expect(!text.contains(Seed.marker), "\(text)")
            #expect(!text.contains(current.digits), "\(text)")
        }
    }

    @Test("Computed once per period, however often the row is drawn or copied; never kept for another period")
    func computedOncePerPeriod() throws {
        let times = Times()
        let entry = OneTimePasswordTests.entry([("TimeOtp-Secret", Seed.ascii)])
        let code = try #require(OneTimeCode(entry) { configuration, seconds throws(OTPError) in
            times.add(seconds)
            return try configuration.code(unixTime: seconds)
        })
        func digits(_ seconds: Double) -> String? {
            guard case .code(let current) = code.display(at: Self.at(seconds)) else { return nil }
            return current.digits
        }
        // RFC 4226 Appendix D, counts 1, 2 and 1 again: a clock set back gets its own code.
        for second in 30..<60 { #expect(digits(Double(second)) == "287082") }
        #expect(times.all == [30])
        for second in 60..<90 { #expect(digits(Double(second)) == "359152") }
        #expect(digits(59) == "287082")
        #expect(times.all == [30, 60, 59])
    }

    /// The times a code was computed for.
    private final class Times: @unchecked Sendable {
        private let lock = NSLock()
        private var seconds: [Int64] = []
        var all: [Int64] { lock.withLock { seconds } }
        func add(_ second: Int64) { lock.withLock { seconds.append(second) } }
    }

    @Test("Same one-time password: only with the same kind, period, digits, algorithm and secret, or the same reason")
    func same() throws {
        func code(_ fields: [(String, String)]) throws -> OneTimeCode {
            try #require(OneTimeCode(OneTimePasswordTests.entry(fields)))
        }
        let base = [("TimeOtp-Secret", Seed.ascii)]
        #expect(try code(base).isSame(as: code([("otp", "otpauth://totp/a?secret=\(Seed.base32)")])), "another convention, the same code")
        let others: [[(String, String)]] = [
            [("TimeOtp-Secret", Seed.marker)], base + [("TimeOtp-Period", "60")], base + [("TimeOtp-Length", "8")],
            base + [("TimeOtp-Algorithm", "HMAC-SHA-256")], [("HmacOtp-Secret", Seed.ascii)], [("TOTP Settings", "30;6")]
        ]
        for fields in others {
            #expect(try !code(base).isSame(as: code(fields)), "\(fields.map(\.0))")
            #expect(try code(fields).isSame(as: code(fields)))
        }
    }

    @Test("A name Kadbix does not read is no one-time password: no row for it alone, and it hides no other convention")
    func unreadName() throws {
        for key in ["TimeOtp-Note", "HmacOtp-Length", "TimeOtp-"] {
            #expect(!EntryField.isOneTimePassword(key), "\(key)")
            #expect(OneTimeCode(OneTimePasswordTests.entry([(key, "a")])) == nil, "\(key)")
            #expect(try Self.current([(key, "a"), ("TOTP Seed", Seed.base32)], at: Self.at(59)).digits == "287082", "\(key)")
        }
        for key in ["TimeOtp-Length", "TimeOtp-Period", "TimeOtp-Algorithm", "HmacOtp-Counter", "TimeOtp-Secret-Other"] {
            #expect(EntryField.isOneTimePassword(key), "\(key): a setting, or a secret whatever its encoding")
        }
    }

    @Test("Same bytes: protected or not, and never only canonically equivalent")
    func sameBytes() {
        #expect(EntryValue.plain("a").hasSameBytes(as: .secret("a")))
        #expect(!EntryValue.plain("a").hasSameBytes(as: .plain("b")))
        #expect(!EntryValue.plain("\u{E9}").hasSameBytes(as: .plain("e\u{301}")))
        #expect(!EntryValue.protected(SecretBytes([0xFF])).hasSameBytes(as: .protected(SecretBytes([0xFE]))))
    }
}
