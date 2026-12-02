// SPDX-License-Identifier: MPL-2.0

extension Array where Element == UInt8 {
    /// Bytes from a hexadecimal string as printed in the standards (spaces and line breaks ignored).
    /// Test-only: non-hex characters are dropped, so a malformed literal shows up as a wrong length in the test.
    init(hex: String) {
        let digits = hex.filter { !$0.isWhitespace }.compactMap(\.hexDigitValue)
        self = stride(from: 0, to: digits.count - 1, by: 2).map { UInt8(digits[$0] << 4 | digits[$0 + 1]) }
    }

    /// The UTF-8 bytes of a string.
    init(utf8 text: String) {
        self = Array(text.utf8)
    }
}
