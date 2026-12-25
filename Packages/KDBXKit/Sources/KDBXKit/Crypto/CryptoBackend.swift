// SPDX-License-Identifier: MPL-2.0
import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

/// Why a cryptographic primitive refused its input.
enum CryptoError: Error, Equatable, Sendable {
    /// The key is not 32 bytes (AES-256, FIPS 197 §5; Twofish with a 256-bit key, paper §4.3).
    case invalidKeyLength
    /// The CBC IV is not one 16-byte block (NIST SP 800-38A §6.2).
    case invalidIVLength
    /// The data is not a whole number of 16-byte blocks where one is required, or has the wrong size.
    case invalidDataLength
    /// The PKCS#7 padding of a decrypted message is malformed (RFC 5652 §6.3).
    case invalidPadding
    /// The platform library reported a failure the inputs do not explain.
    case backendFailure
    /// More random bytes than one call may ask for (see `CryptoBackend.maxRandomByteCount`).
    case randomRequestTooLarge
    /// The stream cipher nonce has the wrong size (12 bytes for ChaCha20, RFC 8439 §2.3; 8 for Salsa20, spec §10).
    case invalidNonceLength
    /// The keystream would need a block past the last block counter; refused rather than wrapped, since wrapping
    /// would reuse keystream (RFC 8439 §2.3: 32-bit counter; Salsa20 spec §10: 64-bit counter).
    case keystreamExhausted
    /// The caller asked a long computation (AES-KDF) to stop.
    case cancelled
}

/// Padding applied by AES-256-CBC. KDBX uses PKCS#7 (docs/specs/README.md §1.2, cipher UUID 31C1F2E6…).
enum CBCPadding: Sendable {
    /// PKCS#7, RFC 5652 §6.3: 1 to 16 bytes, each equal to the pad length.
    case pkcs7
    /// No padding: the data must be whole blocks (NIST SP 800-38A test vectors).
    case none
}

/// Direction of a raw AES operation.
enum AESOperation: Sendable {
    case encrypt, decrypt
}

/// The platform's cryptographic primitives, selected at compile time (ADR 0003).
///
/// Only AES differs between platforms (CommonCrypto on Apple, swift-crypto `_CryptoExtras` on Linux). SHA-2, HMAC and
/// randomness are written once in the extension below against the CryptoKit API, which swift-crypto mirrors on Linux.
/// Requirements receive inputs already validated by the extension: 32-byte key, 16-byte IV, non-empty whole blocks.
protocol CryptoBackend {
    /// AES-256-CBC without padding (NIST SP 800-38A §6.2).
    static func rawAES256CBC(
        _ operation: AESOperation, _ data: [UInt8], key: [UInt8], iv: [UInt8]
    ) throws(CryptoError) -> [UInt8]

    /// AES-256 block encryption (FIPS 197 §5.1) of every 16-byte block of `data` independently (ECB, no padding),
    /// repeated `rounds` times, each round's output being the next round's input.
    static func rawAES256ECBEncrypt(_ data: inout [UInt8], key: [UInt8], rounds: UInt64) throws(CryptoError)
}

#if canImport(CryptoKit)
/// The backend this build uses.
typealias PlatformCrypto = AppleCryptoBackend
#else
/// The backend this build uses.
typealias PlatformCrypto = LinuxCryptoBackend
#endif

extension CryptoBackend {
    static var aesKeyLength: Int { 32 }
    static var aesBlockLength: Int { 16 }

    /// The bytes of a hash or a MAC, copied once. Not `Array(digest)`: the iterator of swift-crypto's `Digest` first makes
    /// an array of its own, and a derived key would stay in that one, freed unwiped (#363).
    static func bytes(of digest: some ContiguousBytes) -> [UInt8] {
        digest.withUnsafeBytes { Array($0) }
    }

    /// SHA-256 (FIPS 180-4 §6.2).
    static func sha256(_ data: [UInt8]) -> [UInt8] {
        bytes(of: SHA256.hash(data: data))
    }

    /// SHA-256 (FIPS 180-4 §6.2) of bytes where they lie, without a copy into an array (a whole vault file).
    static func sha256(of data: Data) -> [UInt8] {
        bytes(of: SHA256.hash(data: data))
    }

    /// SHA-256 (FIPS 180-4 §6.2) of part of an array, where it lies: no copy of a secret to wipe.
    static func sha256(_ data: ArraySlice<UInt8>) -> [UInt8] {
        data.withUnsafeBytes { bytes(of: SHA256.hash(data: $0)) }
    }

    /// SHA-512 (FIPS 180-4 §6.4).
    static func sha512(_ data: [UInt8]) -> [UInt8] {
        bytes(of: SHA512.hash(data: data))
    }

    /// HMAC-SHA-256 (RFC 2104), as used for the KDBX 4 header and block MACs (docs/specs/README.md §1.2).
    static func hmacSHA256(key: [UInt8], message: [UInt8]) -> [UInt8] {
        bytes(of: HMAC<SHA256>.authenticationCode(for: message, using: SymmetricKey(data: key)))
    }

    /// HMAC-SHA-256 (RFC 2104) of `prefix ‖ message`, fed incrementally so that a large message (a 1 MiB KDBX block)
    /// is hashed where it lies instead of being copied after the prefix.
    static func hmacSHA256<Message: Collection<UInt8>>(key: [UInt8], prefix: [UInt8], message: Message) -> [UInt8] {
        var hmac = HMAC<SHA256>(key: SymmetricKey(data: key))
        prefix.withUnsafeBytes { hmac.update(data: $0) }
        let hashedInPlace: Void? = message.withContiguousStorageIfAvailable { hmac.update(data: UnsafeRawBufferPointer($0)) }
        if hashedInPlace == nil {
            Array(message).withUnsafeBytes { hmac.update(data: $0) }
        }
        return bytes(of: hmac.finalize())
    }

    /// Upper bound of one `randomBytes` call: KDBX needs at most 64 bytes at a time (seeds, IVs, inner key), so a
    /// larger request is a bug; the bound also keeps `count * 8` far from overflow.
    static var maxRandomByteCount: Int { 1 << 20 }

    /// `count` bytes from the system's cryptographically secure generator.
    static func randomBytes(count: Int) throws(CryptoError) -> [UInt8] {
        guard count >= 0 else { throw .invalidDataLength }
        guard count <= maxRandomByteCount else { throw .randomRequestTooLarge }
        guard count > 0 else { return [] }
        // CryptoKit has no "random bytes" call; a new SymmetricKey is filled from the system CSPRNG (CryptoKit, and
        // swift-crypto on Linux), so it is the one source both platforms share.
        return SymmetricKey(size: SymmetricKeySize(bitCount: count * 8)).withUnsafeBytes { Array($0) }
    }

    /// Compares two byte strings in time that depends only on their lengths, for MAC checks (AGENTS.md §3.8).
    /// Lengths are public (a MAC has a fixed size), so a length mismatch returns at once.
    @inline(never)
    static func constantTimeEqual(_ lhs: [UInt8], _ rhs: [UInt8]) -> Bool {
        guard lhs.count == rhs.count else { return false }
        var difference: UInt8 = 0
        for index in lhs.indices {
            difference |= lhs[index] ^ rhs[index]
        }
        return difference == 0
    }

    /// Overwrites a buffer that held key material before it is released (AGENTS.md §3.8). Best effort: copies the
    /// array made earlier are not reached. Any plain integer element type (bytes, the 64-bit words of BLAKE2b).
    static func zeroize<Element: FixedWidthInteger>(_ bytes: inout [Element]) {
        bytes.withUnsafeMutableBytes { bytes in
            guard let start = bytes.baseAddress else { return }
            secureZero(start, byteCount: bytes.count)
        }
    }

    /// `zeroize` for an array this function alone holds. Were its storage shared, the wipe would zero a new copy and leave
    /// the secret where it was: a programming error, caught by the tests (debug builds).
    static func zeroizeUnshared<Element: FixedWidthInteger>(_ bytes: inout [Element]) {
        let before = bytes.withUnsafeBytes { $0.baseAddress }
        zeroize(&bytes)
        assert(bytes.isEmpty || bytes.withUnsafeBytes { $0.baseAddress } == before, "a wipe hit a copy of a shared secret")
    }

    /// AES-256 in ECB mode, applied `rounds` times in place; `rounds = 1` is the plain block cipher (FIPS 197).
    static func aes256ECBEncrypt(_ data: inout [UInt8], key: [UInt8], rounds: UInt64) throws(CryptoError) {
        guard key.count == aesKeyLength else { throw .invalidKeyLength }
        guard data.count.isMultiple(of: aesBlockLength) else { throw .invalidDataLength }
        guard rounds > 0, !data.isEmpty else { return }
        try rawAES256ECBEncrypt(&data, key: key, rounds: rounds)
    }

    /// AES-256-CBC encryption (NIST SP 800-38A §6.2), PKCS#7-padded by default.
    static func aes256CBCEncrypt(
        _ plaintext: [UInt8], key: [UInt8], iv: [UInt8], padding: CBCPadding = .pkcs7
    ) throws(CryptoError) -> [UInt8] {
        try checkKeyAndIV(key: key, iv: iv)
        var data = padding == .pkcs7 ? PKCS7.padded(plaintext) : plaintext
        // The padded copy of the plaintext is this function's own; without padding `data` is the caller's array.
        defer { if padding == .pkcs7 { zeroize(&data) } }
        guard data.count.isMultiple(of: aesBlockLength) else { throw .invalidDataLength }
        guard !data.isEmpty else { return [] }
        return try rawAES256CBC(.encrypt, data, key: key, iv: iv)
    }

    /// AES-256-CBC decryption (NIST SP 800-38A §6.2); with PKCS#7, the padding is checked and removed.
    static func aes256CBCDecrypt(
        _ ciphertext: [UInt8], key: [UInt8], iv: [UInt8], padding: CBCPadding = .pkcs7
    ) throws(CryptoError) -> [UInt8] {
        guard key.count == aesKeyLength else { throw .invalidKeyLength }
        guard try PKCS7.checkCBCDecryptionInput(ciphertext, iv: iv, padding: padding) else { return [] }
        var plaintext = try rawAES256CBC(.decrypt, ciphertext, key: key, iv: iv)
        if padding == .pkcs7 { try PKCS7.removePadding(&plaintext) }
        return plaintext
    }

    private static func checkKeyAndIV(key: [UInt8], iv: [UInt8]) throws(CryptoError) {
        guard key.count == aesKeyLength else { throw .invalidKeyLength }
        guard iv.count == aesBlockLength else { throw .invalidIVLength }
    }
}

/// Zeroes `byteCount` bytes. Not inlined, so the stores cannot be removed as dead before the buffer is released.
@inline(never)
func secureZero(_ pointer: UnsafeMutableRawPointer, byteCount: Int) {
    pointer.initializeMemory(as: UInt8.self, repeating: 0, count: byteCount)
}

/// PKCS#7 padding (RFC 5652 §6.3) for the 16-byte block ciphers of KDBX: AES-256 (cipher UUID 31C1F2E6…) and
/// Twofish (G14). One implementation for both, so the padding check cannot drift between ciphers.
enum PKCS7 {
    /// The block length both ciphers share (FIPS 197 §3.1; Twofish paper §1: 128-bit block).
    static let blockLength = 16

    /// The input checks every 16-byte CBC decryption shares (SP 800-38A §6.2), after the cipher has checked its key:
    /// the IV is one block, the ciphertext whole blocks, and an empty ciphertext is refused when padded (PKCS#7 always
    /// adds at least one byte). Returns false when there is nothing to decrypt (empty, no padding).
    static func checkCBCDecryptionInput(
        _ ciphertext: [UInt8], iv: [UInt8], padding: CBCPadding
    ) throws(CryptoError) -> Bool {
        guard iv.count == blockLength else { throw .invalidIVLength }
        guard ciphertext.count.isMultiple(of: blockLength) else { throw .invalidDataLength }
        guard !ciphertext.isEmpty else {
            if padding == .pkcs7 { throw .invalidDataLength }
            return false
        }
        return true
    }

    /// Appends 1 to 16 bytes, each equal to their count; a whole block when the input is already aligned.
    static func padded(_ data: [UInt8]) -> [UInt8] {
        let padLength = blockLength - data.count % blockLength
        return [UInt8](secretCount: data.count + padLength) { padded in
            padded += data
            padded += repeatElement(UInt8(padLength), count: padLength)
        }
    }

    /// RFC 5652 §6.3: the last byte `n` is 1...16 and the last `n` bytes all equal `n`; removes them in place, or
    /// zeroes `data` and throws. The whole last block is read with no early exit, but this is best effort, not a
    /// constant-time guarantee. It matters little: KDBX 4 checks the block HMAC before decrypting; KDBX 3.1 has no
    /// MAC, and is read only.
    static func removePadding(_ data: inout [UInt8]) throws(CryptoError) {
        guard let padByte = data.last, data.count >= blockLength else {
            PlatformCrypto.zeroize(&data)
            throw .invalidPadding
        }
        let padLength = Int(padByte)
        var invalid: UInt8 = (padLength == 0 || padLength > blockLength) ? 1 : 0
        for offset in 1...blockLength {
            let inPadding: UInt8 = offset <= padLength ? 1 : 0
            let differs: UInt8 = data[data.count - offset] != padByte ? 1 : 0
            invalid |= inPadding & differs
        }
        guard invalid == 0 else {
            // The plaintext is refused, but it was decrypted: wipe it rather than free it as is (AGENTS.md §3.8).
            PlatformCrypto.zeroize(&data)
            throw .invalidPadding
        }
        // In place: the storage is kept, so no padded copy is freed unwiped.
        data.removeLast(padLength)
    }
}
