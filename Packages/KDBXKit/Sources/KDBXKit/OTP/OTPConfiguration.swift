// SPDX-License-Identifier: MPL-2.0
import Foundation

/// Why an entry's one-time-password fields give no code. A malformed value is refused rather than turned into a code
/// that would silently be wrong.
public enum OTPError: Error, Equatable, Sendable {
    /// Settings without any secret field.
    case missingSecret
    /// More than one KeePass secret field: "Exactly one of these fields must be present" (keepass.info placeholders).
    case ambiguousSecret
    /// The secret is empty or not valid in its encoding (Base32, hex, Base64).
    case invalidSecret
    /// A length outside 6...8 (`OneTimePassword.digitRange`), or not a number.
    case invalidDigits
    /// A period that is not a whole number of seconds above zero.
    case invalidPeriod
    /// An HOTP counter that is not a decimal number from 0 to 2^64 − 1.
    case invalidCounter
    /// An algorithm other than SHA-1, SHA-256 or SHA-512.
    case unsupportedAlgorithm
    /// A value that is not an `otpauth://totp` or `otpauth://hotp` URI, or a variant Kadbix does not compute (Steam).
    case unsupportedFormat
    /// A time before 1970, where TOTP has no step.
    case invalidTime
}

/// How an entry makes one-time passwords, read from one of the three conventions (docs/specs/KDBX-NOTES.md G11; rules
/// and order in docs/lots/LOT-017-otp.md §Behaviour): KeePassXC's `otp` URI first, then KeePass's `TimeOtp-*`, then
/// `HmacOtp-*`, then the legacy `TOTP Seed` / `TOTP Settings`. The secret stays in wipeable storage and never shows in
/// descriptions (AGENTS.md §3.8).
public struct OTPConfiguration: Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public enum Kind: Sendable, Equatable {
        /// RFC 6238, with the time step X in seconds.
        case totp(period: Int)
        /// RFC 4226, with the counter stored in the entry (KeePass increments it after each use; writing it back is
        /// not part of this lot).
        case hotp(counter: UInt64)
    }

    public let kind: Kind
    public let digits: Int
    public let algorithm: OTPAlgorithm
    private let secret: SecretBytes

    /// Reads `entry`'s one-time-password fields; nil when it has none.
    public init?(_ entry: Entry) throws(OTPError) {
        let fields = Dictionary(entry.fields.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        func text(_ key: String) -> String? { fields[key]?.value.text }
        if let uri = text("otp") {
            self = try Self.keyURI(uri)
        } else if fields.keys.contains(where: { $0.hasPrefix("TimeOtp-") }) {
            self = try Self.keePass(prefix: "TimeOtp-", text, kind: .totp(period: Self.period(text("TimeOtp-Period"))))
        } else if fields.keys.contains(where: { $0.hasPrefix("HmacOtp-") }) {
            self = try Self.keePass(prefix: "HmacOtp-", text, kind: .hotp(counter: Self.counter(text("HmacOtp-Counter"))))
        } else if let seed = text("TOTP Seed") {
            self = try Self.legacy(seed: seed, settings: text("TOTP Settings"))
        } else {
            return nil
        }
    }

    private init(kind: Kind, digits: Int, algorithm: OTPAlgorithm, secret: [UInt8]) throws(OTPError) {
        guard !secret.isEmpty else { throw .invalidSecret }
        guard OneTimePassword.digitRange.contains(digits) else { throw .invalidDigits }
        self.kind = kind
        self.digits = digits
        self.algorithm = algorithm
        self.secret = SecretBytes(secret)
    }

    /// The code at `unixTime` (seconds since 1970) for TOTP; the stored counter's code for HOTP.
    public func code(unixTime: Int64) throws(OTPError) -> String {
        let counter: UInt64
        switch kind {
        case .totp(let period):
            guard let step = OneTimePassword.timeStep(unixTime: unixTime, period: period) else { throw .invalidTime }
            counter = step
        case .hotp(let stored):
            counter = stored
        }
        return OneTimePassword.hotp(secret: secret.bytes, counter: counter, digits: digits, algorithm: algorithm)
    }

    /// Same, at a date.
    public func code(at date: Date) throws(OTPError) -> String {
        try code(unixTime: Int64(date.timeIntervalSince1970.rounded(.down)))
    }

    public var description: String { "OTPConfiguration(\(kind), \(digits) digits, \(algorithm))" }
    public var debugDescription: String { description }
    public var customMirror: Mirror {
        Mirror(self, children: ["kind": kind, "digits": digits, "algorithm": algorithm], displayStyle: .struct)
    }

    // MARK: Conventions

    /// KeePass's fields (keepass.info placeholders, OTP section): exactly one of `<prefix>Secret` (UTF-8),
    /// `-Secret-Hex`, `-Secret-Base32`, `-Secret-Base64`; for TOTP `TimeOtp-Length` (default 6, maximum 8),
    /// `TimeOtp-Period` (default 30), `TimeOtp-Algorithm` (`HMAC-SHA-1` default, `HMAC-SHA-256`, `HMAC-SHA-512`). The
    /// page gives HOTP no length or algorithm field: 6 digits and SHA-1 (RFC 4226).
    private static func keePass(
        prefix: String, _ text: (String) -> String?, kind: Kind
    ) throws(OTPError) -> OTPConfiguration {
        let encodings: [(String, (String) -> [UInt8]?)] = [
            ("Secret", { Array($0.utf8) }), ("Secret-Hex", hexBytes), ("Secret-Base32", Base32.decode),
            ("Secret-Base64", { Data(base64Encoded: $0).map(Array.init) })
        ]
        let present = encodings.compactMap { suffix, decode in text(prefix + suffix).map { (decode, $0) } }
        guard let (decode, value) = present.first else { throw .missingSecret }
        guard present.count == 1 else { throw .ambiguousSecret }
        guard let secret = decode(value) else { throw .invalidSecret }
        let isTOTP = prefix == "TimeOtp-"
        let digits = isTOTP ? try number(text("TimeOtp-Length"), default: 6, error: .invalidDigits) : 6
        let algorithm: OTPAlgorithm
        switch isTOTP ? (text("TimeOtp-Algorithm") ?? "HMAC-SHA-1") : "HMAC-SHA-1" {
        case "HMAC-SHA-1": algorithm = .sha1
        case "HMAC-SHA-256": algorithm = .sha256
        case "HMAC-SHA-512": algorithm = .sha512
        default: throw .unsupportedAlgorithm
        }
        return try OTPConfiguration(kind: kind, digits: digits, algorithm: algorithm, secret: secret)
    }

    /// KeePassXC's `otp` field: a Key URI (`otpauth://TYPE/LABEL?PARAMETERS`, Google's Key Uri Format): `secret`
    /// (Base32, required), `algorithm` (SHA1 default, SHA256, SHA512), `digits` (default 6), `period` (TOTP, default
    /// 30), `counter` (required for HOTP). An `encoder` parameter (Steam) is a variant Kadbix does not compute.
    private static func keyURI(_ uri: String) throws(OTPError) -> OTPConfiguration {
        guard let components = URLComponents(string: uri.trimmingCharacters(in: .whitespacesAndNewlines)),
              components.scheme?.lowercased() == "otpauth" else { throw .unsupportedFormat }
        var query: [String: String] = [:]
        for item in components.queryItems ?? [] where query[item.name.lowercased()] == nil {
            query[item.name.lowercased()] = item.value ?? ""
        }
        guard query["encoder"] == nil else { throw .unsupportedFormat }
        guard let encoded = query["secret"] else { throw .missingSecret }
        guard let secret = Base32.decode(encoded) else { throw .invalidSecret }
        let kind = try uriKind(type: components.host, query)
        let algorithm = try uriAlgorithm(query["algorithm"] ?? "SHA1")
        let digits = try number(query["digits"], default: 6, error: .invalidDigits)
        return try OTPConfiguration(kind: kind, digits: digits, algorithm: algorithm, secret: secret)
    }

    /// The URI's TYPE: `totp` with its `period`, or `hotp` with its required `counter`.
    private static func uriKind(type: String?, _ query: [String: String]) throws(OTPError) -> Kind {
        switch type?.lowercased() {
        case "totp": return .totp(period: try period(query["period"]))
        case "hotp":
            guard query["counter"] != nil else { throw .invalidCounter }
            return .hotp(counter: try counter(query["counter"]))
        default: throw .unsupportedFormat
        }
    }

    /// The URI's `algorithm` value, either case.
    private static func uriAlgorithm(_ name: String) throws(OTPError) -> OTPAlgorithm {
        switch name.uppercased() {
        case "SHA1": .sha1
        case "SHA256": .sha256
        case "SHA512": .sha512
        default: throw .unsupportedAlgorithm
        }
    }

    /// The legacy pair (docs/specs/README.md §TOTP, de facto): `TOTP Seed` in Base32, `TOTP Settings` "period;digits";
    /// absent settings mean 30 s and 6 digits. A digits part that is not a number ("S", Steam) is not computed.
    private static func legacy(seed: String, settings: String?) throws(OTPError) -> OTPConfiguration {
        guard let secret = Base32.decode(seed) else { throw .invalidSecret }
        var period = 30
        var digits = 6
        if let settings {
            let parts = settings.split(separator: ";", omittingEmptySubsequences: false).map(String.init)
            guard parts.count >= 2 else { throw .unsupportedFormat }
            period = try Self.period(parts[0])
            digits = try number(parts[1], default: 6, error: .invalidDigits)
        }
        return try OTPConfiguration(kind: .totp(period: period), digits: digits, algorithm: .sha1, secret: secret)
    }

    // MARK: Values

    private static func number(_ text: String?, default value: Int, error: OTPError) throws(OTPError) -> Int {
        guard let text else { return value }
        guard let number = Int(text.trimmingCharacters(in: .whitespaces)) else { throw error }
        return number
    }

    private static func period(_ text: String?) throws(OTPError) -> Int {
        let period = try number(text, default: 30, error: .invalidPeriod)
        guard period > 0 else { throw .invalidPeriod }
        return period
    }

    private static func counter(_ text: String?) throws(OTPError) -> UInt64 {
        guard let text else { return 0 }
        guard let counter = UInt64(text.trimmingCharacters(in: .whitespaces)) else { throw .invalidCounter }
        return counter
    }

    /// Hex digits, two per byte, either case; nil for an odd length or another character.
    private static func hexBytes(_ text: String) -> [UInt8]? {
        let digits = Array(text.utf8)
        guard digits.count.isMultiple(of: 2) else { return nil }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(digits.count / 2)
        for index in stride(from: 0, to: digits.count, by: 2) {
            guard let high = hexValue(digits[index]), let low = hexValue(digits[index + 1]) else { return nil }
            bytes.append(high << 4 | low)
        }
        return bytes
    }

    private static func hexValue(_ digit: UInt8) -> UInt8? {
        switch digit {
        case 48...57: digit - 48
        case 65...70: digit - 55
        case 97...102: digit - 87
        default: nil
        }
    }
}
