// SPDX-License-Identifier: MPL-2.0
import Foundation

// Readings of the model that more than one feature shares (search, entry detail, one-time passwords).

extension EntryField {
    /// A field of one of the one-time-password conventions (docs/specs/KDBX-NOTES.md G11, docs/specs/README.md §TOTP):
    /// KeePassXC's `otp` URI and legacy `TOTP Seed` / `TOTP Settings`, KeePass's `TimeOtp-*` (TOTP) and `HmacOtp-*`
    /// (HOTP). Their values are seeds or their settings: shown as a code rather than raw (LOT-025), and for a search
    /// to leave out (LOT-024).
    public static func isOneTimePassword(_ key: String) -> Bool {
        key == "otp" || key == "TOTP Seed" || key == "TOTP Settings" || key.hasPrefix("TimeOtp-") || key.hasPrefix("HmacOtp-")
    }

    /// One of those fields that holds the secret itself, not a setting (length, period, algorithm, counter): the `otp`
    /// URI, `TOTP Seed`, and KeePass's `Secret` fields in every encoding. Hidden on screen even when the file stores
    /// it unprotected.
    public static func isOneTimePasswordSecret(_ key: String) -> Bool {
        key == "otp" || key == "TOTP Seed" || key.hasPrefix("TimeOtp-Secret") || key.hasPrefix("HmacOtp-Secret")
    }
}
