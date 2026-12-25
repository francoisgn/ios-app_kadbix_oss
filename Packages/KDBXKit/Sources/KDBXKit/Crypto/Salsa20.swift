// SPDX-License-Identifier: MPL-2.0

/// Salsa20/20 as a stream cipher, D. J. Bernstein, "Salsa20 specification" §10 (https://cr.yp.to/snuffle/spec.pdf):
/// 256-bit key, 64-bit nonce, 64-bit block counter.
///
/// KDBX uses it as inner random stream ID 2 (docs/specs/README.md §1.2), the default of KDBX 3.1 files.
typealias Salsa20 = BlockKeystream<Salsa20Core>

extension BlockKeystream where Core == Salsa20Core {
    /// A Salsa20 keystream from a 32-byte key, an 8-byte nonce and the first block's counter (spec §10: 0).
    convenience init(key: [UInt8], nonce: [UInt8], counter: UInt64 = 0) throws(CryptoError) {
        self.init(core: try Salsa20Core(key: key, nonce: nonce), counter: counter)
    }
}

/// The Salsa20 expansion function for 32-byte keys (spec §9) over the Salsa20 hash function (spec §8).
struct Salsa20Core: KeystreamBlockFunction {
    static let keyLength = 32
    static let nonceLength = 8
    /// Spec §10: blocks 0 … 2^64 - 1.
    static var maxCounter: UInt64 { .max }

    /// The 16-word input with the counter words (8, 9) left at 0 (spec §9, §10).
    private var state: [UInt32]

    init(key: [UInt8], nonce: [UInt8]) throws(CryptoError) {
        guard key.count == Self.keyLength else { throw .invalidKeyLength }
        guard nonce.count == Self.nonceLength else { throw .invalidNonceLength }
        // Spec §9, 32-byte key: (σ0, k0, σ1, n, σ2, k1, σ3) with σ = "expand 32-byte k"; spec §10: n = nonce ‖ counter.
        // Words: 0 σ0, 1-4 key[0..<16], 5 σ1, 6-7 nonce, 8-9 counter, 10 σ2, 11-14 key[16..<32], 15 σ3.
        var keyWords = [UInt32](littleEndianWordsOf: key, count: 8)
        defer { PlatformCrypto.zeroizeUnshared(&keyWords) }
        let nonceWords = [UInt32](littleEndianWordsOf: nonce, count: 2)
        state = [UInt32](secretCount: 16) { words in
            words.append(0x6170_7865)
            words += keyWords[0..<4]
            words += [0x3320_646E, nonceWords[0], nonceWords[1], 0, 0, 0x7962_2D32]
            words += keyWords[4..<8]
            words.append(0x6B20_6574)
        }
    }

    /// The Salsa20 hash function of spec §8 on a 64-byte input (exposed for the spec's own examples).
    static func hash(_ input: [UInt8]) -> [UInt8] {
        let words = [UInt32](littleEndianWordsOf: input, count: 16)
        var output = [UInt8](repeating: 0, count: keystreamBlockLength)
        output.withUnsafeMutableBytes { bytes in
            bytes.storeLittleEndianWords(hash((
                words[0], words[1], words[2], words[3], words[4], words[5], words[6], words[7],
                words[8], words[9], words[10], words[11], words[12], words[13], words[14], words[15]
            )))
        }
        return output
    }

    /// Spec §10: block `counter` is Salsa20_k(nonce ‖ counter), counter as 8 little-endian bytes (words 8 and 9).
    func block(counter: UInt64, into block: UnsafeMutableRawBufferPointer) {
        block.storeLittleEndianWords(Self.hash((
            state[0], state[1], state[2], state[3], state[4], state[5], state[6], state[7],
            UInt32(truncatingIfNeeded: counter), UInt32(truncatingIfNeeded: counter >> 32),
            state[10], state[11], state[12], state[13], state[14], state[15]
        )))
    }

    // Short names on purpose: they are the spec's own (words x0 … x15, quarterround y0 … y3).
    // swiftlint:disable identifier_name

    /// Spec §8: ten double rounds (§6: column round §5, then row round §4) on a copy, then the input is added back.
    /// Sixteen locals rather than an array: this is the hot loop of every Salsa20 inner stream.
    @inline(__always)
    private static func hash(_ input: KeystreamWords) -> KeystreamWords {
        let (s0, s1, s2, s3, s4, s5, s6, s7, s8, s9, s10, s11, s12, s13, s14, s15) = input
        var x0 = s0, x1 = s1, x2 = s2, x3 = s3, x4 = s4, x5 = s5, x6 = s6, x7 = s7
        var x8 = s8, x9 = s9, x10 = s10, x11 = s11, x12 = s12, x13 = s13, x14 = s14, x15 = s15
        for _ in 0..<10 {
            // Column round, spec §5.
            quarterRound(&x0, &x4, &x8, &x12)
            quarterRound(&x5, &x9, &x13, &x1)
            quarterRound(&x10, &x14, &x2, &x6)
            quarterRound(&x15, &x3, &x7, &x11)
            // Row round, spec §4.
            quarterRound(&x0, &x1, &x2, &x3)
            quarterRound(&x5, &x6, &x7, &x4)
            quarterRound(&x10, &x11, &x8, &x9)
            quarterRound(&x15, &x12, &x13, &x14)
        }
        return (
            x0 &+ s0, x1 &+ s1, x2 &+ s2, x3 &+ s3, x4 &+ s4, x5 &+ s5, x6 &+ s6, x7 &+ s7,
            x8 &+ s8, x9 &+ s9, x10 &+ s10, x11 &+ s11, x12 &+ s12, x13 &+ s13, x14 &+ s14, x15 &+ s15
        )
    }

    /// Spec §3: y1, then y2, y3 and y0 change in place.
    @inline(__always)
    private static func quarterRound(_ y0: inout UInt32, _ y1: inout UInt32, _ y2: inout UInt32, _ y3: inout UInt32) {
        y1 ^= (y0 &+ y3).rotatedLeft(by: 7)
        y2 ^= (y1 &+ y0).rotatedLeft(by: 9)
        y3 ^= (y2 &+ y1).rotatedLeft(by: 13)
        y0 ^= (y3 &+ y2).rotatedLeft(by: 18)
    }
    // swiftlint:enable identifier_name

    mutating func zeroize() {
        PlatformCrypto.zeroizeUnshared(&state)
    }
}
