// SPDX-License-Identifier: MPL-2.0

extension CryptoBackend {
    /// Inner random stream ID 3 (docs/specs/README.md §1.2 "Inner encryption", https://keepass.info/help/kb/kdbx.html):
    /// H = SHA-512(K), key = H[0..<32], nonce = H[32..<44], K being the inner header's key (ID 2, "should" be 64 bytes;
    /// any length is read).
    ///
    /// The initial block counter is not in the spec: 0 (docs/specs/KDBX-NOTES.md G7), confirmed black-box in LOT-009 on
    /// files written by pykeepass 4.2.0 and KeePassXC 2.7.6 (`InnerStreamFixtureTests`: every protected value decodes).
    static func innerStreamChaCha20(key: [UInt8]) throws(CryptoError) -> ChaCha20 {
        var hash = sha512(key)
        defer { zeroizeUnshared(&hash) }
        var cipherKey = Array(hash[0..<32])
        defer { zeroizeUnshared(&cipherKey) }
        return try ChaCha20(key: cipherKey, nonce: Array(hash[32..<44]), counter: 0)
    }

    /// Inner random stream ID 2 (docs/specs/README.md §1.2 "Inner encryption"): key = SHA-256(K), nonce =
    /// E8 30 09 4B 97 20 5D 2A, stream from block 0 as Salsa20 spec §10 defines it.
    static func innerStreamSalsa20(key: [UInt8]) throws(CryptoError) -> Salsa20 {
        var hash = sha256(key)
        defer { zeroizeUnshared(&hash) }
        return try Salsa20(key: hash, nonce: innerStreamSalsa20Nonce, counter: 0)
    }

    /// The fixed Salsa20 nonce of the KDBX inner stream (docs/specs/README.md §1.2 "Inner encryption").
    static var innerStreamSalsa20Nonce: [UInt8] { [0xE8, 0x30, 0x09, 0x4B, 0x97, 0x20, 0x5D, 0x2A] }
}
