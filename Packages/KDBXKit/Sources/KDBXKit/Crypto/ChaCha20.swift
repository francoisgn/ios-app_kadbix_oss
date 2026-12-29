// SPDX-License-Identifier: MPL-2.0

/// ChaCha20 as a raw stream cipher, RFC 8439 §2.4 (no Poly1305): 256-bit key, 96-bit nonce, 32-bit block counter.
///
/// KDBX 4 uses it as the outer cipher (UUID D6038A2B…, 12-byte IV) and as inner random stream ID 3
/// (docs/specs/README.md §1.2). The initial counter is a parameter: RFC 8439's examples start at 1 or 0, and the
/// KDBX outer cipher's start value is gap G7 of docs/specs/KDBX-NOTES.md, decided elsewhere.
typealias ChaCha20 = BlockKeystream<ChaCha20Core>

extension BlockKeystream where Core == ChaCha20Core {
    /// A ChaCha20 keystream from a 32-byte key, a 12-byte nonce and the first block's counter (RFC 8439 §2.4).
    /// No default counter: each caller states its start value and where it comes from (G7).
    convenience init(key: [UInt8], nonce: [UInt8], counter: UInt32) throws(CryptoError) {
        self.init(core: try ChaCha20Core(key: key, nonce: nonce), counter: UInt64(counter))
    }
}

/// The ChaCha20 block function, RFC 8439 §2.3.
struct ChaCha20Core: KeystreamBlockFunction {
    static let keyLength = 32
    static let nonceLength = 12
    /// RFC 8439 §2.3: "The block counter is a 32-bit" word; the last block is 2^32 - 1.
    static var maxCounter: UInt64 { UInt64(UInt32.max) }

    /// The 16-word input state with the counter word (12) left at 0 (RFC 8439 §2.3).
    private var state: [UInt32]

    init(key: [UInt8], nonce: [UInt8]) throws(CryptoError) {
        guard key.count == Self.keyLength else { throw .invalidKeyLength }
        guard nonce.count == Self.nonceLength else { throw .invalidNonceLength }
        // RFC 8439 §2.3: words 0-3 "expand 32-byte k", 4-11 the key, 12 the counter, 13-15 the nonce, little-endian.
        var keyWords = [UInt32](littleEndianWordsOf: key, count: 8)
        defer { PlatformCrypto.zeroizeUnshared(&keyWords) }
        state = [UInt32](secretCount: 16) { state in
            state += [0x6170_7865, 0x3320_646E, 0x7962_2D32, 0x6B20_6574]
            state += keyWords
            state.append(0)
            state += [UInt32](littleEndianWordsOf: nonce, count: 3)
        }
    }

    // Short names on purpose: they are the RFC's own (state words, quarter-round a, b, c, d).
    // swiftlint:disable identifier_name

    /// RFC 8439 §2.3: 20 rounds (10 column + diagonal pairs) on a copy of the state, then the state is added back.
    /// Sixteen locals rather than an array: this is the hot loop of every ChaCha20 database.
    func block(counter: UInt64, into block: UnsafeMutableRawBufferPointer) {
        let s0 = state[0], s1 = state[1], s2 = state[2], s3 = state[3]
        let s4 = state[4], s5 = state[5], s6 = state[6], s7 = state[7]
        let s8 = state[8], s9 = state[9], s10 = state[10], s11 = state[11]
        let s12 = UInt32(truncatingIfNeeded: counter), s13 = state[13], s14 = state[14], s15 = state[15]
        var x0 = s0, x1 = s1, x2 = s2, x3 = s3, x4 = s4, x5 = s5, x6 = s6, x7 = s7
        var x8 = s8, x9 = s9, x10 = s10, x11 = s11, x12 = s12, x13 = s13, x14 = s14, x15 = s15
        for _ in 0..<10 {
            // Column round.
            Self.quarterRound(&x0, &x4, &x8, &x12)
            Self.quarterRound(&x1, &x5, &x9, &x13)
            Self.quarterRound(&x2, &x6, &x10, &x14)
            Self.quarterRound(&x3, &x7, &x11, &x15)
            // Diagonal round.
            Self.quarterRound(&x0, &x5, &x10, &x15)
            Self.quarterRound(&x1, &x6, &x11, &x12)
            Self.quarterRound(&x2, &x7, &x8, &x13)
            Self.quarterRound(&x3, &x4, &x9, &x14)
        }
        let words = (
            x0 &+ s0, x1 &+ s1, x2 &+ s2, x3 &+ s3, x4 &+ s4, x5 &+ s5, x6 &+ s6, x7 &+ s7,
            x8 &+ s8, x9 &+ s9, x10 &+ s10, x11 &+ s11, x12 &+ s12, x13 &+ s13, x14 &+ s14, x15 &+ s15
        )
        block.storeLittleEndianWords(words)
    }

    /// RFC 8439 §2.1.
    @inline(__always)
    private static func quarterRound(_ a: inout UInt32, _ b: inout UInt32, _ c: inout UInt32, _ d: inout UInt32) {
        a &+= b; d ^= a; d = d.rotatedLeft(by: 16)
        c &+= d; b ^= c; b = b.rotatedLeft(by: 12)
        a &+= b; d ^= a; d = d.rotatedLeft(by: 8)
        c &+= d; b ^= c; b = b.rotatedLeft(by: 7)
    }
    // swiftlint:enable identifier_name

    mutating func zeroize() {
        PlatformCrypto.zeroizeUnshared(&state)
    }
}
