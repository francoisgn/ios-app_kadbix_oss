// SPDX-License-Identifier: MPL-2.0

/// BLAKE2b (RFC 7693), the hash function H of Argon2 (RFC 9106 §3.2). Pure Swift: CryptoKit has no BLAKE2.
///
/// Incremental: `update` any number of times, then `finalize` once. Keyed hashing (RFC 7693 §3.3) is supported for
/// completeness and for the RFC 7693 Appendix E self-test; Argon2 uses it unkeyed.
struct BLAKE2b {
    /// Largest digest and key size in bytes, `nn` and `kk` (RFC 7693 §2.1).
    static let maxOutputLength = 64
    static let maxKeyLength = 64
    /// Block size `bb` in bytes (RFC 7693 §2.1).
    private static let blockLength = 128

    /// IV[0..7] (RFC 7693 §2.6): the SHA-512 initial hash value (RFC 6234 §6.3).
    private static let initializationVector: [UInt64] = [
        0x6A09_E667_F3BC_C908, 0xBB67_AE85_84CA_A73B, 0x3C6E_F372_FE94_F82B, 0xA54F_F53A_5F1D_36F1,
        0x510E_527F_ADE6_82D1, 0x9B05_688C_2B3E_6C1F, 0x1F83_D9AB_FB41_BD6B, 0x5BE0_CD19_137E_2179
    ]

    /// SIGMA[0..9] (RFC 7693 §2.7); rounds 10 and 11 reuse SIGMA[0] and SIGMA[1] (`i mod 10`, §3.2).
    private static let sigma: [[Int]] = [
        [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15],
        [14, 10, 4, 8, 9, 15, 13, 6, 1, 12, 0, 2, 11, 7, 5, 3],
        [11, 8, 12, 0, 5, 2, 15, 13, 10, 14, 3, 6, 7, 1, 9, 4],
        [7, 9, 3, 1, 13, 12, 11, 14, 2, 6, 5, 10, 4, 0, 15, 8],
        [9, 0, 5, 7, 2, 4, 10, 15, 14, 1, 11, 12, 6, 8, 3, 13],
        [2, 12, 6, 10, 0, 11, 8, 3, 4, 13, 7, 5, 15, 14, 1, 9],
        [12, 5, 1, 15, 14, 13, 4, 10, 0, 7, 6, 3, 9, 2, 8, 11],
        [13, 11, 7, 14, 12, 1, 3, 9, 5, 0, 15, 4, 8, 6, 2, 10],
        [6, 15, 14, 9, 11, 3, 0, 8, 12, 2, 13, 7, 1, 4, 10, 5],
        [10, 2, 8, 4, 7, 6, 1, 5, 15, 11, 9, 14, 3, 12, 13, 0]
    ]

    /// The words (a, b, c, d) of each of the eight G calls of one round (RFC 7693 §3.2).
    private static let mixedWords: [[Int]] = [
        [0, 4, 8, 12], [1, 5, 9, 13], [2, 6, 10, 14], [3, 7, 11, 15],
        [0, 5, 10, 15], [1, 6, 11, 12], [2, 7, 8, 13], [3, 4, 9, 14]
    ]

    private let outputLength: Int
    /// State vector h[0..7] (RFC 7693 §3.3).
    private var state: [UInt64]
    /// Bytes not yet compressed. Holds up to one full block, kept back until more data arrives, because the last
    /// block must be compressed with the final-block flag (RFC 7693 §3.3).
    private var pending: [UInt8] = []
    /// Offset counter t: bytes compressed so far (RFC 7693 §3.2). Low and high 64-bit words.
    private var counterLow: UInt64 = 0
    private var counterHigh: UInt64 = 0

    /// A hasher producing `outputLength` bytes (1...64), keyed when `key` is not empty (at most 64 bytes).
    init(outputLength: Int, key: [UInt8] = []) throws(CryptoError) {
        guard (1...Self.maxOutputLength).contains(outputLength) else { throw .invalidDataLength }
        guard key.count <= Self.maxKeyLength else { throw .invalidKeyLength }
        self.outputLength = outputLength
        // Parameter block p[0] = 0x0101kknn, p[1..7] = 0 (RFC 7693 §2.5), XORed into h[0] (§3.3).
        state = Self.initializationVector
        state[0] ^= 0x0101_0000 ^ (UInt64(key.count) << 8) ^ UInt64(outputLength)
        // One block for the hasher's whole life: `pending` never holds more, so the message bytes never move.
        pending.reserveCapacity(Self.blockLength)
        if !key.isEmpty {
            // The key, zero-padded to a full block, is d[0] (RFC 7693 §3.3).
            pending += key
            pending += repeatElement(0, count: Self.blockLength - key.count)
        }
    }

    /// Absorbs more message bytes.
    mutating func update(_ bytes: some Collection<UInt8>) {
        for byte in bytes {
            if pending.count == Self.blockLength {
                compress(isLast: false)
                pending.removeAll(keepingCapacity: true)
            }
            pending.appendReserved(byte)
        }
    }

    /// The digest: the first `outputLength` bytes of h[0..7], little-endian (RFC 7693 §3.3).
    mutating func finalize() -> [UInt8] {
        compress(isLast: true)
        let digest = [UInt8](secretCount: outputLength) { digest in
            for index in 0..<outputLength {
                digest.append(UInt8(truncatingIfNeeded: state[index >> 3] >> UInt64((index & 7) << 3)))
            }
        }
        PlatformCrypto.zeroizeUnshared(&state)
        PlatformCrypto.zeroizeUnshared(&pending)
        return digest
    }

    /// One-shot BLAKE2b of `data`.
    static func hash(_ data: [UInt8], outputLength: Int = maxOutputLength, key: [UInt8] = []) throws(CryptoError)
        -> [UInt8] {
        var hasher = try BLAKE2b(outputLength: outputLength, key: key)
        hasher.update(data)
        return hasher.finalize()
    }

    /// Compresses the pending bytes, zero-padded to one block, with function F (RFC 7693 §3.2).
    private mutating func compress(isLast: Bool) {
        let (sum, overflow) = counterLow.addingReportingOverflow(UInt64(pending.count))
        counterLow = sum
        if overflow { counterHigh &+= 1 }

        var message = [UInt64](repeating: 0, count: 16)
        for (index, byte) in pending.enumerated() {
            message[index >> 3] |= UInt64(byte) << UInt64((index & 7) << 3)
        }

        var work = state + Self.initializationVector
        work[12] ^= counterLow
        work[13] ^= counterHigh
        if isLast { work[14] = ~work[14] }

        for round in 0..<12 {
            let schedule = Self.sigma[round % 10]
            // Four column steps, then four diagonal steps, each taking the next two scheduled words.
            for (step, words) in Self.mixedWords.enumerated() {
                Self.mix(&work, words, message[schedule[2 * step]], message[schedule[2 * step + 1]])
            }
        }
        for index in 0..<8 {
            state[index] ^= work[index] ^ work[index + 8]
        }
        PlatformCrypto.zeroizeUnshared(&message)
        PlatformCrypto.zeroizeUnshared(&work)
    }

    /// Mixing function G on words (a, b, c, d) of `work`, with the BLAKE2b rotations (R1, R2, R3, R4) =
    /// (32, 24, 16, 63) (RFC 7693 §2.1, §3.1).
    private static func mix(_ work: inout [UInt64], _ indices: [Int], _ x: UInt64, _ y: UInt64) {
        let (wordA, wordB, wordC, wordD) = (indices[0], indices[1], indices[2], indices[3])
        work[wordA] = work[wordA] &+ work[wordB] &+ x
        work[wordD] = rotateRight(work[wordD] ^ work[wordA], by: 32)
        work[wordC] = work[wordC] &+ work[wordD]
        work[wordB] = rotateRight(work[wordB] ^ work[wordC], by: 24)
        work[wordA] = work[wordA] &+ work[wordB] &+ y
        work[wordD] = rotateRight(work[wordD] ^ work[wordA], by: 16)
        work[wordC] = work[wordC] &+ work[wordD]
        work[wordB] = rotateRight(work[wordB] ^ work[wordC], by: 63)
    }
}

/// `value >>> count` on 64 bits (RFC 7693 §2.3, RFC 9106 §2), `count` in 1...63.
@inline(__always)
func rotateRight(_ value: UInt64, by count: UInt64) -> UInt64 {
    (value >> count) | (value << (64 &- count))
}
