// SPDX-License-Identifier: MPL-2.0
import Foundation

// Readings of the model that more than one feature shares (search, entry detail, one-time passwords).

extension EntryValue {
    /// The same bytes, protected by the file or not: no text copy of a secret, and no canonical equivalence.
    public func hasSameBytes(as other: EntryValue) -> Bool {
        switch (self, other) {
        case (.plain(let lhs), .plain(let rhs)): lhs.utf8.elementsEqual(rhs.utf8)
        case (.plain(let text), .protected(let secret)), (.protected(let secret), .plain(let text)):
            text.utf8.elementsEqual(secret.bytes)
        case (.protected(let lhs), .protected(let rhs)): lhs.bytes == rhs.bytes
        }
    }
}

extension EntryField {
    /// A field of one of the one-time-password conventions (docs/specs/KDBX-NOTES.md G11, docs/specs/README.md §TOTP):
    /// KeePassXC's `otp` URI and legacy `TOTP Seed` / `TOTP Settings`, KeePass's `TimeOtp-*` (TOTP) and `HmacOtp-*`
    /// (HOTP), only the names KeePass defines, and any `Secret` field of theirs: a `TimeOtp-Note` is an ordinary field.
    /// Their values are seeds or their settings: shown as a code rather than raw (LOT-025), and for a search
    /// to leave out (LOT-024).
    public static func isOneTimePassword(_ key: String) -> Bool {
        isOneTimePasswordSecret(key) || oneTimePasswordSettings.contains(key)
    }

    /// The fields that set a code up without its secret (keepass.info placeholders, OTP section; docs/specs/README.md §TOTP).
    private static let oneTimePasswordSettings: Set = [
        "TOTP Settings", "TimeOtp-Length", "TimeOtp-Period", "TimeOtp-Algorithm", "HmacOtp-Counter"
    ]

    /// One of those fields that holds the secret itself, not a setting (length, period, algorithm, counter): the `otp`
    /// URI, `TOTP Seed`, and KeePass's `Secret` fields in every encoding. Hidden on screen even when the file stores
    /// it unprotected.
    public static func isOneTimePasswordSecret(_ key: String) -> Bool {
        key == "otp" || key == "TOTP Seed" || key.hasPrefix("TimeOtp-Secret") || key.hasPrefix("HmacOtp-Secret")
    }

    /// Whether a value holds a Key URI (`otpauth://TYPE/LABEL?secret=…`, Google's Key Uri Format) anywhere: it holds a seed,
    /// whatever the name of the field. Percent-encoded in another URL or without its slashes included, and so is an
    /// authenticator's export (`otpauth-migration://`). In capitals too: a scheme has no case (RFC 3986 §3.1). Scans the bytes
    /// once: a search reads every value.
    static func holdsKeyURI(_ value: String) -> Bool {
        let scheme = Array("otpauth".utf8)
        let utf8 = value.utf8
        var matched = 0
        var index = utf8.startIndex
        while index != utf8.endIndex {
            let byte = utf8[index] | 0x20
            index = utf8.index(after: index)
            // The scheme's first letter is nowhere else in it: a broken match can only start again at this byte.
            matched = byte == scheme[matched] ? matched + 1 : byte == scheme[0] ? 1 : 0
            guard matched == scheme.count else { continue }
            let rest = utf8[index...].lazy.map { $0 | 0x20 }
            if [":", "%", "-migration"].contains(where: { rest.starts(with: $0.utf8) }) { return true }
            matched = 0
        }
        return false
    }
}

extension InheritableSetting {
    /// The setting in force for a group whose parent's is `parent`: `inherit` takes it, `enabled` and `disabled` set it.
    public func resolved(parent: Bool) -> Bool {
        switch self {
        case .inherit: parent
        case .enabled: true
        case .disabled: false
        }
    }
}

extension Optional where Wrapped == InheritableSetting {
    /// An absent element reads as `inherit` (the XSD's "null").
    public func resolved(parent: Bool) -> Bool {
        (self ?? .inherit).resolved(parent: parent)
    }
}
