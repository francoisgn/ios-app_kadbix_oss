// SPDX-License-Identifier: MPL-2.0
import Testing
@testable import KDBXKit

/// The platform backend (CryptoKit + CommonCrypto on Apple, swift-crypto on Linux) against official vectors.
/// The same tests run on both platforms (ADR 0003).
@Suite("Crypto backend")
struct CryptoBackendTests {
    private typealias Backend = PlatformCrypto

    // MARK: SHA-256, SHA-512 (FIPS 180-4)

    /// NIST CSRC "Examples with intermediate values" SHA256.pdf and SHA512.pdf (one-block "abc", two-block message);
    /// empty message: CAVP SHA256ShortMsg.rsp `Len = 0` and NIST SHA2_Additional.pdf SHA-512 #1.
    @Test("SHA-256 matches the FIPS 180-4 examples", arguments: [
        ("abc", "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"),
        ("", "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"),
        ("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq",
         "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1")
    ])
    func sha256(message: String, digest: String) {
        #expect(Backend.sha256([UInt8](utf8: message)) == [UInt8](hex: digest))
    }

    @Test("SHA-512 matches the FIPS 180-4 examples", arguments: [
        ("abc", """
            ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a\
            2192992a274fc1a836ba3c23a3feebbd454d4423643ce80e2a9ac94fa54ca49f
            """),
        ("", """
            cf83e1357eefb8bdf1542850d66d8007d620e4050b5715dc83f4a921d36ce9ce\
            47d0d13c5d85f2b0ff8318d2877eec2f63b931bd47417a81a538327af927da3e
            """),
        ("abcdefghbcdefghicdefghijdefghijkefghijklfghijklmghijklmnhijklmnoijklmnopjklmnopqklmnopqrlmnopqrsmnopqrstnopqrstu",
         """
            8e959b75dae313da8cf4f72814fc143f8f7779c6eb9f7fa17299aeadb6889018\
            501d289e4900f7e4331b99dec4b5433ac7d329eeb6dd26545e96e55b874be909
            """)
    ])
    func sha512(message: String, digest: String) {
        #expect(Backend.sha512([UInt8](utf8: message)) == [UInt8](hex: digest))
    }

    // MARK: HMAC-SHA-256 (RFC 2104, vectors RFC 4231 §4.2-4.5, 4.7, 4.8)

    @Test("HMAC-SHA-256 matches RFC 4231 test cases 1-4, 6, 7", arguments: [
        // Test case 1
        ([UInt8](repeating: 0x0B, count: 20), [UInt8](utf8: "Hi There"),
         "b0344c61d8db38535ca8afceaf0bf12b881dc200c9833da726e9376c2e32cff7"),
        // Test case 2
        ([UInt8](utf8: "Jefe"), [UInt8](utf8: "what do ya want for nothing?"),
         "5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843"),
        // Test case 3
        ([UInt8](repeating: 0xAA, count: 20), [UInt8](repeating: 0xDD, count: 50),
         "773ea91e36800e46854db8ebd09181a72959098b3ef8c122d9635514ced565fe"),
        // Test case 4
        ([UInt8](1...25), [UInt8](repeating: 0xCD, count: 50),
         "82558a389a443c0ea4cc819899f2083a85f0faa3e578f8077a2e3ff46729665b"),
        // Test case 6: key longer than the block size is hashed first
        ([UInt8](repeating: 0xAA, count: 131), [UInt8](utf8: "Test Using Larger Than Block-Size Key - Hash Key First"),
         "60e431591ee0b67f0d8a26aacbf5b77f8e0bc6213728c5140546040f0ee37f54"),
        // Test case 7
        ([UInt8](repeating: 0xAA, count: 131), [UInt8](utf8: """
            This is a test using a larger than block-size key and a larger than block-size data. \
            The key needs to be hashed before being used by the HMAC algorithm.
            """),
         "9b09ffa71b942fcb27635fbcd5b0e944bfdc63644f0713938a7f51535c3a35e2")
    ])
    func hmacSHA256(key: [UInt8], message: [UInt8], mac: String) {
        #expect(Backend.hmacSHA256(key: key, message: message) == [UInt8](hex: mac))
    }

    // MARK: AES-256 block (FIPS 197) and ECB (NIST SP 800-38A F.1.5)

    @Test("AES-256 block encryption matches FIPS 197 Appendix C.3")
    func aes256Block() throws {
        var block = [UInt8](hex: "00112233445566778899aabbccddeeff")
        try Backend.aes256ECBEncrypt(&block, key: [UInt8](0...31), rounds: 1)
        #expect(block == [UInt8](hex: "8ea2b7ca516745bfeafc49904b496089"))
    }

    @Test("AES-256 ECB encrypts each block independently (SP 800-38A F.1.5)")
    func aes256ECB() throws {
        var data = Self.sp80038aPlaintext
        try Backend.aes256ECBEncrypt(&data, key: Self.sp80038aKey, rounds: 1)
        #expect(data == [UInt8](hex: """
            f3eed1bdb5d2a03c064b5a7e3db181f8 591ccb10d410ed26dc5ba74a31362870
            b6ed21b99ca6f4f9f153e7b1beafed1d 23304b7a39f9f3ff067d8d8f9e24ecc7
            """))
    }

    @Test("AES-256 ECB with zero rounds leaves the data unchanged")
    func aes256ECBZeroRounds() throws {
        var data = Self.sp80038aPlaintext
        try Backend.aes256ECBEncrypt(&data, key: Self.sp80038aKey, rounds: 0)
        #expect(data == Self.sp80038aPlaintext)
    }

    @Test("AES-256 ECB refuses a wrong key size or a partial block")
    func aes256ECBInvalid() {
        var data = [UInt8](repeating: 0, count: 16)
        #expect(throws: CryptoError.invalidKeyLength) {
            try Backend.aes256ECBEncrypt(&data, key: [UInt8](repeating: 0, count: 16), rounds: 1)
        }
        var partial = [UInt8](repeating: 0, count: 17)
        #expect(throws: CryptoError.invalidDataLength) {
            try Backend.aes256ECBEncrypt(&partial, key: Self.sp80038aKey, rounds: 1)
        }
    }

    // MARK: AES-256-CBC (NIST SP 800-38A F.2.5, F.2.6) and PKCS#7 (RFC 5652 §6.3)

    static let sp80038aKey = [UInt8](hex: "603deb1015ca71be2b73aef0857d77811f352c073b6108d72d9810a30914dff4")
    static let sp80038aIV = [UInt8](hex: "000102030405060708090a0b0c0d0e0f")
    static let sp80038aPlaintext = [UInt8](hex: """
        6bc1bee22e409f96e93d7e117393172a ae2d8a571e03ac9c9eb76fac45af8e51
        30c81c46a35ce411e5fbc1191a0a52ef f69f2445df4f9b17ad2b417be66c3710
        """)
    static let sp80038aCBCCiphertext = [UInt8](hex: """
        f58c4c04d6e5f1ba779eabfb5f7bfbd6 9cfc4e967edb808d679f777bc6702c7d
        39f23369a9d9bacfa530e26304231461 b2eb05e2c39be9fcda6c19078c6a9d1b
        """)

    @Test("AES-256-CBC encryption without padding matches SP 800-38A F.2.5")
    func cbcEncrypt() throws {
        let ciphertext = try Backend.aes256CBCEncrypt(
            Self.sp80038aPlaintext, key: Self.sp80038aKey, iv: Self.sp80038aIV, padding: .none)
        #expect(ciphertext == Self.sp80038aCBCCiphertext)
    }

    @Test("AES-256-CBC decryption without padding matches SP 800-38A F.2.6")
    func cbcDecrypt() throws {
        let plaintext = try Backend.aes256CBCDecrypt(
            Self.sp80038aCBCCiphertext, key: Self.sp80038aKey, iv: Self.sp80038aIV, padding: .none)
        #expect(plaintext == Self.sp80038aPlaintext)
    }

    @Test("PKCS#7: padding adds 1 to 16 bytes and round-trips", arguments: [0, 1, 15, 16, 17, 64])
    func pkcs7RoundTrip(length: Int) throws {
        let message = [UInt8]((0..<length).map { UInt8(truncatingIfNeeded: $0) })
        let ciphertext = try Backend.aes256CBCEncrypt(message, key: Self.sp80038aKey, iv: Self.sp80038aIV)
        #expect(ciphertext.count == (length / 16 + 1) * 16)
        let raw = try Backend.aes256CBCDecrypt(ciphertext, key: Self.sp80038aKey, iv: Self.sp80038aIV, padding: .none)
        let padByte = UInt8(16 - length % 16)
        #expect(Array(raw.suffix(Int(padByte))) == [UInt8](repeating: padByte, count: Int(padByte)))
        #expect(try Backend.aes256CBCDecrypt(ciphertext, key: Self.sp80038aKey, iv: Self.sp80038aIV) == message)
    }

    @Test("PKCS#7: a bad padding is refused", arguments: [
        "000102030405060708090a0b0c0d0e00", // pad length 0
        "000102030405060708090a0b0c0d0e11", // pad length 17 > block
        "000102030405060708090a0b0c0d0503", // last 3 bytes must all be 03
        "0f0f0f0f0f0f0f0f0f0f0f0f0f0f0f10" // 16 bytes of 0x10 expected, one is 0x0f
    ])
    func pkcs7BadPadding(lastBlock: String) throws {
        // Encrypt the forged padded plaintext raw, so only the padding check can refuse it.
        let ciphertext = try Backend.aes256CBCEncrypt(
            [UInt8](hex: lastBlock), key: Self.sp80038aKey, iv: Self.sp80038aIV, padding: .none)
        #expect(throws: CryptoError.invalidPadding) {
            try Backend.aes256CBCDecrypt(ciphertext, key: Self.sp80038aKey, iv: Self.sp80038aIV)
        }
    }

    @Test("PKCS#7 removal works in place and wipes the plaintext when the padding is bad (AGENTS.md §3.8)", arguments: [
        "000102030405060708090a0b0c0d0e00", "000102030405060708090a0b0c0d0503", "0102"
    ])
    func pkcs7RemovalWipes(lastBlock: String) {
        var data = [UInt8](hex: lastBlock)
        #expect(throws: CryptoError.invalidPadding) { try PKCS7.removePadding(&data) }
        #expect(data.allSatisfy { $0 == 0 })
        var valid = [UInt8](hex: "41424344") + [UInt8](repeating: 12, count: 12)
        let storage = valid.withUnsafeBufferPointer { $0.baseAddress }
        #expect(throws: Never.self) { try PKCS7.removePadding(&valid) }
        #expect(valid == [0x41, 0x42, 0x43, 0x44])
        // Same storage: no unpadded copy, so no padded copy is left behind unwiped.
        #expect(valid.withUnsafeBufferPointer { $0.baseAddress } == storage)
    }

    @Test("AES-256-CBC refuses a wrong key, IV or ciphertext length")
    func cbcInvalidSizes() {
        let key = Self.sp80038aKey, iv = Self.sp80038aIV
        #expect(throws: CryptoError.invalidKeyLength) {
            try Backend.aes256CBCEncrypt([1, 2, 3], key: Array(key.prefix(16)), iv: iv)
        }
        #expect(throws: CryptoError.invalidIVLength) {
            try Backend.aes256CBCEncrypt([1, 2, 3], key: key, iv: Array(iv.prefix(12)))
        }
        #expect(throws: CryptoError.invalidDataLength) {
            try Backend.aes256CBCDecrypt([UInt8](repeating: 0, count: 31), key: key, iv: iv)
        }
        #expect(throws: CryptoError.invalidDataLength) {
            try Backend.aes256CBCDecrypt([], key: key, iv: iv)
        }
        #expect(throws: CryptoError.invalidDataLength) {
            try Backend.aes256CBCEncrypt([1, 2, 3], key: key, iv: iv, padding: .none)
        }
    }

    // MARK: Random bytes, constant-time comparison

    @Test("Random bytes have the requested length and differ between calls")
    func randomBytes() throws {
        #expect(try Backend.randomBytes(count: 0).isEmpty)
        let first = try Backend.randomBytes(count: 32), second = try Backend.randomBytes(count: 32)
        #expect(first.count == 32)
        #expect(first != second) // 2^-256 chance of a false failure
        #expect(throws: CryptoError.invalidDataLength) { try Backend.randomBytes(count: -1) }
    }

    @Test("Random bytes are capped at 1 MiB per call")
    func randomBytesUpperBound() throws {
        #expect(try Backend.randomBytes(count: 1 << 20).count == 1 << 20)
        #expect(throws: CryptoError.randomRequestTooLarge) { try Backend.randomBytes(count: (1 << 20) + 1) }
        #expect(throws: CryptoError.randomRequestTooLarge) { try Backend.randomBytes(count: Int.max) }
    }

    @Test("Constant-time comparison: equal, one bit different, different lengths")
    func constantTimeEqual() {
        let mac = [UInt8](hex: "b0344c61d8db38535ca8afceaf0bf12b881dc200c9833da726e9376c2e32cff7")
        #expect(Backend.constantTimeEqual(mac, mac))
        #expect(Backend.constantTimeEqual([], []))
        var flipped = mac
        flipped[31] ^= 0x01
        #expect(!Backend.constantTimeEqual(mac, flipped))
        #expect(!Backend.constantTimeEqual(mac, Array(mac.prefix(31))))
    }
}
