// SPDX-License-Identifier: MPL-2.0
import Foundation

/// Why an entry's one-time-password fields give no code. A malformed value is refused rather than turned into a code
/// that would silently be wrong.
public enum OTPError: Error, Equatable, Sendable {
    /// Settings without any secret field.
    case missingSecret
    /// More than one KeePass secret field ("Exactly one of these fields must be present", keepass.info placeholders),
    /// or a field or `otp` URI parameter stored twice with different values: no source says which one counts.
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
    /// A value that is not an `otpauth://totp` or `otpauth://hotp` URI, a variant Kadbix does not compute (Steam), or an
    /// `otp` or setting field that is not text.
    case unsupportedFormat
    /// A time before 1970, where TOTP has no step, or a date that is not finite or out of the 64-bit seconds range.
    case invalidTime
}

/// How an entry makes one-time passwords, read from one of the three conventions (docs/specs/KDBX-NOTES.md G11; rules
/// and order in docs/lots/LOT-017-otp.md §Behaviour): KeePassXC's `otp` URI first, then KeePass's `TimeOtp-*`, then
/// `HmacOtp-*`, then the legacy `TOTP Seed` / `TOTP Settings`. The secret stays in wipeable storage and never shows in
/// descriptions (AGENTS.md §3.8); decoding temporaries are wiped, the entry's own strings and CryptoKit's key copy
/// cannot be (LOT-017 §Behaviour).
public struct OTPConfiguration: Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    /// Counter-based (HOTP) or time-based (TOTP).
    public enum Kind: Sendable, Equatable {
        /// RFC 6238, with the time step X in seconds.
        case totp(period: Int)
        /// RFC 4226, with the counter stored in the entry (KeePass increments it after each use; writing it back is
        /// not part of this lot).
        case hotp(counter: UInt64)
    }

    /// TOTP with its period, or HOTP with its stored counter.
    public let kind: Kind
    /// The code's length, within `OneTimePassword.digitRange`.
    public let digits: Int
    /// The HMAC's hash.
    public let algorithm: OTPAlgorithm
    private let secret: SecretBytes

    /// Reads `entry`'s one-time-password fields (`EntryField.isOneTimePassword`); nil when it has none (an `otp` field
    /// holding only white space counts as none). An `otp` value that is not a supported URI falls through to the next
    /// convention present; a malformed value inside the convention used throws, and so does one of its fields (those Kadbix reads) stored
    /// twice with different values or holding bytes that are not text.
    public init?(_ entry: Entry) throws(OTPError) {
        let fields = Dictionary(entry.fields.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        func text(_ key: String) -> String? { fields[key]?.value.text }
        let hasTimeOtp = fields.keys.contains { $0.hasPrefix("TimeOtp-") && EntryField.isOneTimePassword($0) }
        let hasHmacOtp = fields.keys.contains { $0.hasPrefix("HmacOtp-") && EntryField.isOneTimePassword($0) }
        let hasLegacy = fields["TOTP Seed"] != nil || fields["TOTP Settings"] != nil
        // Any `otp` field with something in it counts, not only the first: a blank one never hides another, and beside
        // it is a repeat with a different value (`checkFields`).
        let hasOTP = entry.fields.contains {
            $0.key == "otp" && $0.value.text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != true
        }
        if hasOTP, let otp = fields["otp"] {
            do throws(OTPError) {
                guard let uri = otp.value.text else { throw .unsupportedFormat }
                try Self.checkFields(of: entry) { $0 == "otp" }
                self = try Self.keyURI(uri)
                return
            } catch .unsupportedFormat where hasTimeOtp || hasHmacOtp || hasLegacy {
                // Not a URI Kadbix reads: the entry's other convention gives the code.
            }
        }
        if hasTimeOtp {
            try Self.checkFields(of: entry) { Self.isRead($0, prefix: "TimeOtp-", ["Length", "Period", "Algorithm"]) }
            self = try Self.keePass(prefix: "TimeOtp-", text, kind: .totp(period: Self.period(text("TimeOtp-Period"))))
        } else if hasHmacOtp {
            try Self.checkFields(of: entry) { Self.isRead($0, prefix: "HmacOtp-", ["Counter"]) }
            self = try Self.keePass(prefix: "HmacOtp-", text, kind: .hotp(counter: Self.counter(text("HmacOtp-Counter"))))
        } else if hasLegacy {
            try Self.checkFields(of: entry) { $0 == "TOTP Seed" || $0 == "TOTP Settings" }
            guard let seed = text("TOTP Seed") else { throw .missingSecret }
            self = try Self.legacy(seed: seed, settings: text("TOTP Settings"))
        } else {
            return nil
        }
    }

    private init(kind: Kind, digits: Int, algorithm: OTPAlgorithm, secret: SecretBytes) throws(OTPError) {
        guard !secret.bytes.isEmpty else { throw .invalidSecret }
        guard OneTimePassword.digitRange.contains(digits) else { throw .invalidDigits }
        self.kind = kind
        self.digits = digits
        self.algorithm = algorithm
        self.secret = secret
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
        // `bytes` shares the stored buffer (no copy to wipe); CryptoKit copies it into a `SymmetricKey` it does not
        // let us wipe.
        return try OneTimePassword.hotp(secret: secret.bytes, counter: counter, digits: digits, algorithm: algorithm)
    }

    /// Same, at a date; `.invalidTime` for a date that is not finite or out of the 64-bit seconds range.
    public func code(at date: Date) throws(OTPError) -> String {
        guard let seconds = Int64(exactly: date.timeIntervalSince1970.rounded(.down)) else { throw .invalidTime }
        return try code(unixTime: seconds)
    }

    /// Gives the same codes: same kind, digits, algorithm and secret, whatever the convention they were read from.
    func isSame(as other: OTPConfiguration) -> Bool {
        kind == other.kind && digits == other.digits && algorithm == other.algorithm && secret.bytes == other.secret.bytes
    }

    public var description: String { "OTPConfiguration(\(kind), \(digits) digits, \(algorithm))" }
    public var debugDescription: String { description }
    public var customMirror: Mirror {
        Mirror(self, children: ["kind": kind, "digits": digits, "algorithm": algorithm], displayStyle: .struct)
    }

    // MARK: Conventions

    /// Refuses the fields of one convention when a key is stored twice with different values (KeePass entry help: a
    /// name "must be unique (within the entry)", so none counts over the other) or when a value is not text, which
    /// would otherwise read as absent and take a default.
    private static func checkFields(of entry: Entry, in convention: (String) -> Bool) throws(OTPError) {
        var seen: [String: String] = [:]
        for field in entry.fields where convention(field.key) {
            guard let text = field.value.text else {
                throw EntryField.isOneTimePasswordSecret(field.key) ? .invalidSecret : .unsupportedFormat
            }
            guard seen.updateValue(text, forKey: field.key) ?? text == text else { throw .ambiguousSecret }
        }
    }

    /// A KeePass field that `keePass` reads: one of the secret's encodings or of the convention's `settings`. Another name
    /// with the same prefix (`TimeOtp-Note`) is not one of KeePass's and changes nothing.
    private static func isRead(_ key: String, prefix: String, _ settings: [String]) -> Bool {
        (["Secret", "Secret-Hex", "Secret-Base32", "Secret-Base64"] + settings).contains { key == prefix + $0 }
    }

    /// KeePass's fields (keepass.info placeholders, OTP section): exactly one of `<prefix>Secret` (UTF-8),
    /// `-Secret-Hex`, `-Secret-Base32`, `-Secret-Base64`; for TOTP `TimeOtp-Length` (default 6, maximum 8),
    /// `TimeOtp-Period` (default 30), `TimeOtp-Algorithm` (`HMAC-SHA-1` default, `HMAC-SHA-256`, `HMAC-SHA-512`). The
    /// page gives HOTP no length or algorithm field: 6 digits and SHA-1 (RFC 4226).
    private static func keePass(
        prefix: String, _ text: (String) -> String?, kind: Kind
    ) throws(OTPError) -> OTPConfiguration {
        let encodings: [(String, (String) -> [UInt8]?)] = [
            ("Secret", { Array($0.utf8) }), ("Secret-Hex", hexBytes), ("Secret-Base32", Base32.decode),
            ("Secret-Base64", base64Bytes)
        ]
        let present = encodings.compactMap { suffix, decode in text(prefix + suffix).map { (decode, $0) } }
        guard let (decode, value) = present.first else { throw .missingSecret }
        guard present.count == 1 else { throw .ambiguousSecret }
        // Held in wipeable storage at once, so that a later refusal (digits, algorithm) wipes it too.
        guard let decoded = decode(value) else { throw .invalidSecret }
        let secret = SecretBytes(decoded)
        let isTOTP = prefix == "TimeOtp-"
        let digits = isTOTP ? try number(text("TimeOtp-Length"), default: 6, error: .invalidDigits) : 6
        let name = isTOTP ? text("TimeOtp-Algorithm")?.trimmingCharacters(in: .whitespacesAndNewlines) : nil
        let algorithm: OTPAlgorithm
        switch name ?? "HMAC-SHA-1" {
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
        // A raw space (a label "Example:alice smith", as people type it) is not valid in a URI: encoded here, so that
        // parsing does not depend on how a Foundation version treats it. A raw '#' would start a fragment and swallow
        // the parameters; the Key Uri Format has no fragment, so it is encoded too.
        let text = uri.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " ", with: "%20").replacingOccurrences(of: "#", with: "%23")
        guard let components = URLComponents(string: text),
              components.scheme?.lowercased() == "otpauth" else { throw .unsupportedFormat }
        // The type first: another one is a format Kadbix does not read, whatever its parameters (so it falls through).
        let type = components.host?.lowercased()
        guard type == "totp" || type == "hotp" else { throw .unsupportedFormat }
        var query: [String: String] = [:]
        for item in components.queryItems ?? [] {
            let name = item.name.lowercased(), value = item.value ?? ""
            let isRead = ["secret", "algorithm", "digits", "period", "counter"].contains(name)
            guard query.updateValue(value, forKey: name) ?? value == value || !isRead else { throw .ambiguousSecret }
        }
        guard query["encoder"] == nil else { throw .unsupportedFormat }
        guard let encoded = query["secret"] else { throw .missingSecret }
        guard let decoded = Base32.decode(encoded) else { throw .invalidSecret }
        let secret = SecretBytes(decoded)
        let kind = try uriKind(type: type, query)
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
    /// absent settings mean 30 s and 6 digits. A digits part "S" (Steam) is a variant Kadbix does not compute
    /// (`.unsupportedFormat`, like the URI's `encoder`); another non-number is `.invalidDigits`.
    private static func legacy(seed: String, settings: String?) throws(OTPError) -> OTPConfiguration {
        guard let decoded = Base32.decode(seed) else { throw .invalidSecret }
        let secret = SecretBytes(decoded)
        var period = 30
        var digits = 6
        if let settings {
            let parts = settings.split(separator: ";", omittingEmptySubsequences: false).map(String.init)
            guard parts.count >= 2 else { throw .unsupportedFormat }
            period = try Self.period(parts[0])
            guard parts[1].trimmingCharacters(in: .whitespacesAndNewlines).uppercased() != "S" else { throw .unsupportedFormat }
            digits = try number(parts[1], default: 6, error: .invalidDigits)
        }
        return try OTPConfiguration(kind: .totp(period: period), digits: digits, algorithm: .sha1, secret: secret)
    }

    // MARK: Values

    private static func number(_ text: String?, default value: Int, error: OTPError) throws(OTPError) -> Int {
        guard let text else { return value }
        guard let number = Int(text.trimmingCharacters(in: .whitespacesAndNewlines)) else { throw error }
        return number
    }

    private static func period(_ text: String?) throws(OTPError) -> Int {
        let period = try number(text, default: 30, error: .invalidPeriod)
        guard period > 0 else { throw .invalidPeriod }
        return period
    }

    private static func counter(_ text: String?) throws(OTPError) -> UInt64 {
        guard let text else { return 0 }
        guard let counter = UInt64(text.trimmingCharacters(in: .whitespacesAndNewlines)) else { throw .invalidCounter }
        return counter
    }

    /// Hex digits, two per byte, either case; nil for an odd length or another character. The copy of the digits is
    /// wiped.
    private static func hexBytes(_ text: String) -> [UInt8]? {
        var digits = Array(text.utf8)
        defer { PlatformCrypto.zeroize(&digits) }
        guard digits.count.isMultiple(of: 2) else { return nil }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(digits.count / 2)
        for index in stride(from: 0, to: digits.count, by: 2) {
            guard let high = hexValue(digits[index]), let low = hexValue(digits[index + 1]) else { return nil }
            bytes.append(high << 4 | low)
        }
        return bytes
    }

    /// Base64 (Foundation); the intermediate `Data` is wiped.
    private static func base64Bytes(_ text: String) -> [UInt8]? {
        guard var data = Data(base64Encoded: text) else { return nil }
        defer { data.resetBytes(in: data.startIndex..<data.endIndex) }
        return Array(data)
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
