// SPDX-License-Identifier: MPL-2.0
import Testing
@testable import KDBXKit

/// Salsa20/20 with a 256-bit key and a 64-bit nonce, from D. J. Bernstein, "Salsa20 specification"
/// (https://cr.yp.to/snuffle/spec.pdf, 2005-04-27), and the eSTREAM "verified" test vectors for 256-bit keys (ECRYPT
/// Stream Cipher Project, `submissions/salsa20/full/verified.test-vectors`, revision 210).
///
/// The vectors are read from `Fixtures/vectors/chacha20-salsa20.json`, whose header records their provenance:
/// ecrypt.eu.org was unreachable from the session, so the eSTREAM file was read from two independent mirrors whose
/// 256-bit sections are identical, GaloisInc/saw-script (BSD-3-Clause) and daviddesmet/NaCl.Core (MIT); only the
/// ECRYPT test data (keys, IVs, keystream bytes, xor-digests) was taken, no code.
@Suite("Salsa20")
struct Salsa20Tests {
    /// Spec §8 examples (the PDF's decimal lists, converted to hex by script): the Salsa20 hash function, the core
    /// without key expansion. The 1 000 000-fold iteration example is left out (slow in a debug build).
    @Test("Core matches the Salsa20 spec §8 examples", arguments: vectors(group: "salsa20-hash"))
    func core(vector: TestVector) {
        #expect(Salsa20Core.hash(vector.hex("input")) == vector.hex("output"))
    }

    /// Spec §9: Salsa20_{k0,k1}(n) with k0 = 1…16, k1 = 201…216, n = 101…116. Spec §10 splits n into the nonce
    /// v = n[0..<8] and the little-endian block counter n[8..<16], so this block is the keystream at that counter.
    @Test("32-byte key expansion matches the Salsa20 spec §9 example", arguments: vectors(group: "salsa20-keystream"))
    func expansion(vector: TestVector) throws {
        let counter = try #require(UInt64(exactly: vector.int("counter")))
        let cipher = try Salsa20(key: vector.hex("key"), nonce: vector.hex("nonce"), counter: counter)
        let expected = vector.hex("keystream")
        #expect(try keystream(cipher, count: expected.count) == expected)
    }

    /// eSTREAM Sets 1-6: every published segment (`stream@<offset>`, up to offset 131 008) and the xor-digest, the
    /// XOR of every 64-byte block of the whole stream (not defined in the file; it matches all eight vectors).
    @Test("Keystream matches the eSTREAM verified vectors (256-bit keys)", arguments: vectors(group: "salsa20-estream"))
    func estream(vector: TestVector) throws {
        let length = vector.int("length")
        try #require(length > 0)
        let stream = try keystream(Salsa20(key: vector.hex("key"), nonce: vector.hex("iv")), count: length)
        let segments = vector.fields.keys.filter { $0.hasPrefix("stream@") }
        #expect(segments.count == 4)
        for field in segments {
            let offset = try #require(Int(field.dropFirst("stream@".count)))
            let bytes = vector.hex(field)
            try #require(offset + bytes.count <= stream.count)
            #expect(Array(stream[offset..<offset + bytes.count]) == bytes, "\(field)")
        }
        var digest = [UInt8](repeating: 0, count: 64)
        for (index, byte) in stream.enumerated() {
            digest[index % 64] ^= byte
        }
        #expect(digest == vector.hex("xor-digest"))
    }

    /// Guards against a vector file that is missing or lost entries (the loader then returns fewer vectors).
    @Test("All Salsa20 vectors are present")
    func vectorCount() {
        #expect(Self.vectors(group: "salsa20-hash").count == 3)
        #expect(Self.vectors(group: "salsa20-keystream").count == 1)
        #expect(Self.vectors(group: "salsa20-estream").count == 8)
    }

    static func vectors(group: String) -> [TestVector] {
        TestVectors.load("chacha20-salsa20").filter { $0.string("group") == group }
    }

    // MARK: Counter, key and nonce limits

    /// Spec §10: the stream is the blocks for counters 0 … 2^64 - 1. The last block is usable; the byte after it
    /// is refused with a typed error, never by wrapping to counter 0.
    @Test("Counter overflow is a typed error, not a wrap")
    func counterOverflow() throws {
        let cipher = try Salsa20(key: [UInt8](repeating: 1, count: 32), nonce: [UInt8](repeating: 2, count: 8), counter: .max)
        #expect(try keystream(cipher, count: 64).count == 64)
        var oneMore: [UInt8] = [0x42]
        #expect(throws: CryptoError.keystreamExhausted) { try cipher.xor(&oneMore) }
        #expect(oneMore == [0x42])
    }

    /// Spec §9 also defines 16-byte keys; KDBX always gives 32 (SHA-256 output), so only 32 is accepted.
    @Test("Key other than 32 bytes is refused", arguments: [0, 16, 31, 33])
    func invalidKey(length: Int) {
        #expect(throws: CryptoError.invalidKeyLength) {
            _ = try Salsa20(key: [UInt8](repeating: 0, count: length), nonce: [UInt8](repeating: 0, count: 8))
        }
    }

    @Test("Nonce other than 8 bytes is refused", arguments: [0, 7, 9, 12, 16])
    func invalidNonce(length: Int) {
        #expect(throws: CryptoError.invalidNonceLength) {
            _ = try Salsa20(key: [UInt8](repeating: 0, count: 32), nonce: [UInt8](repeating: 0, count: length))
        }
    }
}
