// SPDX-License-Identifier: MPL-2.0

/// Base32 decoding (RFC 4648 §6, alphabet A–Z then 2–7, "=" padding), as one-time-password secrets use it.
/// Lenient where people type secrets by hand (LOT-017 §Intended differences; RFC 4648 §3.2 and §3.3 let the referring
/// specification relax padding and ignored characters): letters of either case, white space anywhere (spaces, tabs,
/// line breaks: Unicode White_Space, as the `otp` field is trimmed), padding optional
/// but only at the end. Refused: any other character, and a length no whole byte count gives (RFC 4648 §6: the
/// last quantum has 2, 4, 5 or 7 characters).
public enum Base32 {
    /// The bytes `text` encodes, or nil when it is not Base32. The 5-bit symbols decoded on the way are wiped.
    public static func decode(_ text: String) -> [UInt8]? {
        var symbols: [UInt8] = []
        // At most one symbol per byte of text: reserved, so the symbols of a secret never move.
        symbols.reserveCapacity(text.utf8.count)
        defer { PlatformCrypto.zeroize(&symbols) }
        var padding = false
        for scalar in text.unicodeScalars where !scalar.properties.isWhitespace {
            if scalar == "=" {
                padding = true
                continue
            }
            guard !padding, let value = value(of: scalar) else { return nil }
            symbols.appendReserved(value)
        }
        guard [0, 2, 4, 5, 7].contains(symbols.count % 8) else { return nil }
        var bytes: [UInt8] = []
        // Sized once: a reallocation would leave a copy of the secret behind.
        bytes.reserveCapacity(symbols.count * 5 / 8)
        var buffer: UInt32 = 0
        var bits = 0
        for symbol in symbols {
            buffer = (buffer << 5) | UInt32(symbol)
            bits += 5
            if bits >= 8 {
                bits -= 8
                bytes.append(UInt8(truncatingIfNeeded: buffer >> UInt32(bits)))
            }
        }
        buffer = 0
        return bytes
    }

    /// The 5-bit value of one character (RFC 4648 §6, Table 3), either case.
    private static func value(of scalar: Unicode.Scalar) -> UInt8? {
        switch scalar {
        case "A"..."Z": UInt8(scalar.value - 65)
        case "a"..."z": UInt8(scalar.value - 97)
        case "2"..."7": UInt8(scalar.value - 50 + 26)
        default: nil
        }
    }
}
