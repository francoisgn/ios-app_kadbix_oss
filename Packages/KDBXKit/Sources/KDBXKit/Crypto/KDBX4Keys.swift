// SPDX-License-Identifier: MPL-2.0

/// The KDBX 4 keys derived from the master seed S and the transformed key T = KDF(R) (docs/specs/README.md §1.2,
/// https://keepass.info/help/kb/kdbx.html "Key computation" and "HMAC block stream"):
/// cipher key = SHA-256(S ‖ T); HMAC base key = SHA-512(S ‖ T ‖ 0x01); block i key = SHA-512(UInt64 LE i ‖ base);
/// header HMAC key = block key of i = 0xFFFFFFFFFFFFFFFF.
///
/// Both keys are held in `SecretBytes`, wiped when the last copy of this value goes (AGENTS.md §3.8).
struct KDBX4Keys: Sendable {
    /// The index whose block key authenticates the header (kdbx.html: "SHA-512(0xFFFFFFFFFFFFFFFF ‖ K)").
    static let headerIndex = UInt64.max

    private let cipher: SecretBytes
    private let base: SecretBytes

    /// Derives the cipher key and the HMAC base key from S (header field 4, 32 bytes) and T.
    init(seed: [UInt8], transformedKey: [UInt8]) {
        // S ‖ T ‖ 0x01 in one buffer of its final size; the cipher key hashes all but the last byte.
        var input = [UInt8](secretCount: seed.count + transformedKey.count + 1) { input in
            input += seed
            input += transformedKey
            input.append(0x01)
        }
        defer { PlatformCrypto.zeroizeUnshared(&input) }
        cipher = SecretBytes(PlatformCrypto.sha256(input[..<(input.count - 1)]))
        base = SecretBytes(PlatformCrypto.sha512(input))
    }

    /// Cipher key = SHA-256(S ‖ T), the AES-256 or ChaCha20 key of the payload.
    var cipherKey: [UInt8] { cipher.bytes }
    /// HMAC base key = SHA-512(S ‖ T ‖ 0x01).
    var hmacBase: [UInt8] { base.bytes }

    /// The key of the header HMAC: the block key of index 0xFFFFFFFFFFFFFFFF.
    func headerHMACKey() -> [UInt8] {
        blockHMACKey(index: Self.headerIndex)
    }

    /// Block key K_i = SHA-512(UInt64 LE i ‖ base).
    func blockHMACKey(index: UInt64) -> [UInt8] {
        let base = base.bytes
        var input = [UInt8](secretCount: 8 + base.count) { input in
            input.appendLittleEndian(index)
            input += base
        }
        defer { PlatformCrypto.zeroizeUnshared(&input) }
        return PlatformCrypto.sha512(input)
    }

    /// The MAC stored before block i: HMAC-SHA-256(K_i, UInt64 LE i ‖ Int32 LE size ‖ data). The size is the data's
    /// count; a block never holds more than Int32.max bytes (the writer splits, the reader read the size as Int32).
    /// The data is hashed in place, not copied.
    func blockHMAC<Block: Collection<UInt8>>(index: UInt64, data: Block) -> [UInt8] {
        var prefix = [UInt8]()
        prefix.appendLittleEndian(index)
        prefix.appendLittleEndian(Int32(truncatingIfNeeded: data.count))
        var key = blockHMACKey(index: index)
        defer { PlatformCrypto.zeroizeUnshared(&key) }
        return PlatformCrypto.hmacSHA256(key: key, prefix: prefix, message: data)
    }
}
