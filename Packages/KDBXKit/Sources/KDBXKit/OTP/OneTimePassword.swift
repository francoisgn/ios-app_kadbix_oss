// SPDX-License-Identifier: MPL-2.0
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

/// The HMAC behind a one-time password: SHA-1 for HOTP (RFC 4226 §5.2); TOTP "MAY use HMAC-SHA-256 or HMAC-SHA-512"
/// (RFC 6238 §1.2).
public enum OTPAlgorithm: Sendable, Equatable, CaseIterable {
    /// HMAC-SHA-1, HOTP's and TOTP's default.
    case sha1
    /// HMAC-SHA-256.
    case sha256
    /// HMAC-SHA-512.
    case sha512
}

/// HOTP and TOTP codes.
public enum OneTimePassword {
    /// The digits a code may have: "Implementations MUST extract a 6-digit code at a minimum and possibly 7 and 8-digit
    /// code" (RFC 4226 §5.3); KeePass: "the maximum is 8" (keepass.info placeholders, TimeOtp-Length).
    public static let digitRange = 6...8

    /// HOTP (RFC 4226 §5.3): HMAC of the 8-byte big-endian counter, dynamic truncation (offset = low 4 bits of the
    /// last byte, 4 bytes from there, last 31 bits), modulo 10^digits, written with leading zeros. Digits outside
    /// `digitRange` throw `.invalidDigits` (beyond 9, 10^digits would not fit the 32-bit reduction).
    public static func hotp(secret: [UInt8], counter: UInt64, digits: Int, algorithm: OTPAlgorithm) throws(OTPError) -> String {
        guard digitRange.contains(digits) else { throw .invalidDigits }
        let message = (0..<8).map { UInt8(truncatingIfNeeded: counter >> (56 - 8 * $0)) }
        let mac = hmac(algorithm, key: secret, message: message)
        let offset = Int(mac[mac.count - 1] & 0x0F)
        let binary = (UInt32(mac[offset] & 0x7F) << 24) | (UInt32(mac[offset + 1]) << 16)
            | (UInt32(mac[offset + 2]) << 8) | UInt32(mac[offset + 3])
        var modulus: UInt32 = 1
        for _ in 0..<digits { modulus *= 10 }
        let text = String(binary % modulus)
        return String(repeating: "0", count: max(0, digits - text.count)) + text
    }

    /// TOTP's T (RFC 6238 §4.2): floor((unix time − T0) / X) with T0 = 0; nil before 1970 or for a step under one
    /// second. 64 bits, so times past 2038 work (§4.2 "MUST support a time value T larger than a 32-bit integer").
    public static func timeStep(unixTime: Int64, period: Int) -> UInt64? {
        guard unixTime >= 0, period > 0 else { return nil }
        return UInt64(unixTime) / UInt64(period)
    }

    /// Seconds until the next step begins (1...period), for the countdown ring; 0 when the inputs have no step.
    public static func secondsRemaining(unixTime: Int64, period: Int) -> Int {
        guard unixTime >= 0, period > 0 else { return 0 }
        return period - Int(UInt64(unixTime) % UInt64(period))
    }

    private static func hmac(_ algorithm: OTPAlgorithm, key: [UInt8], message: [UInt8]) -> [UInt8] {
        let key = SymmetricKey(data: key)
        switch algorithm {
        case .sha1: return PlatformCrypto.bytes(of: HMAC<Insecure.SHA1>.authenticationCode(for: message, using: key))
        case .sha256: return PlatformCrypto.bytes(of: HMAC<SHA256>.authenticationCode(for: message, using: key))
        case .sha512: return PlatformCrypto.bytes(of: HMAC<SHA512>.authenticationCode(for: message, using: key))
        }
    }
}
