// SPDX-License-Identifier: MPL-2.0
import Foundation

// Readings of the model that more than one feature shares (search, entry detail, one-time passwords).

extension EntryField {
    /// A field of one of the one-time-password conventions (docs/specs/KDBX-NOTES.md G11, docs/specs/README.md §TOTP):
    /// KeePassXC's `otp` URI and legacy `TOTP Seed` / `TOTP Settings`, KeePass's `TimeOtp-*` (TOTP) and `HmacOtp-*`
    /// (HOTP). Their values are seeds or their settings: never searched, shown as a code rather than raw (LOT-025).
    public static func isOneTimePassword(_ key: String) -> Bool {
        key == "otp" || key == "TOTP Seed" || key == "TOTP Settings" || key.hasPrefix("TimeOtp-") || key.hasPrefix("HmacOtp-")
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
