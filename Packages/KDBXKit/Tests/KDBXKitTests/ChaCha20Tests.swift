// SPDX-License-Identifier: MPL-2.0
import Testing
@testable import KDBXKit

/// ChaCha20 as a raw stream cipher (RFC 8439 §2.3-2.4, no Poly1305), against the RFC's own vectors, read from
/// `Fixtures/vectors/chacha20-salsa20.json` (extracted by script from https://www.rfc-editor.org/rfc/rfc8439.txt;
/// each vector names its section).
@Suite("ChaCha20 (RFC 8439)")
struct ChaCha20Tests {
    /// A key for the limit tests (any 32 bytes do).
    static let sequentialKey = [UInt8](0...31)

    /// RFC 8439 §2.3.2 (block count 1) and Appendix A.1 #1-#5 (counters 0, 1, 1, 2, 0): one block each; the
    /// serialized block is the first 64 keystream bytes.
    @Test("Block function matches RFC 8439 §2.3.2 and Appendix A.1", arguments: vectors(group: "chacha20-keystream"))
    func blockFunction(vector: TestVector) throws {
        let counter = try #require(UInt32(exactly: vector.int("counter")))
        let cipher = try ChaCha20(key: vector.hex("key"), nonce: vector.hex("nonce"), counter: counter)
        let expected = vector.hex("keystream")
        #expect(try keystream(cipher, count: expected.count) == expected)
    }

    /// RFC 8439 §2.4.2 ("Sunscreen", 114 bytes, counter 1) and Appendix A.2 #1-#3 (counters 0, 1 and 42; 64, 375
    /// and 127 bytes): encryption, then decryption with the same operation.
    @Test("Encryption matches RFC 8439 §2.4.2 and Appendix A.2", arguments: vectors(group: "chacha20-encrypt"))
    func encryption(vector: TestVector) throws {
        let key = vector.hex("key"), nonce = vector.hex("nonce")
        let counter = try #require(UInt32(exactly: vector.int("counter")))
        let plaintext = vector.hex("plaintext")
        var data = plaintext
        try ChaCha20(key: key, nonce: nonce, counter: counter).xor(&data)
        #expect(data == vector.hex("ciphertext"))
        try ChaCha20(key: key, nonce: nonce, counter: counter).xor(&data)
        #expect(data == plaintext)
    }

    /// Guards against a vector file that is missing or lost entries (the loader then returns fewer vectors).
    @Test("All RFC 8439 vectors are present")
    func vectorCount() {
        #expect(Self.vectors(group: "chacha20-keystream").count == 6)
        #expect(Self.vectors(group: "chacha20-encrypt").count == 4)
    }

    static func vectors(group: String) -> [TestVector] {
        TestVectors.load("chacha20-salsa20").filter { $0.string("group") == group }
    }

    // MARK: Counter, key and nonce limits

    /// RFC 8439 §2.3: the block counter is 32 bits. The last block (counter 2^32 - 1) is usable; the byte after it
    /// is refused with a typed error, never by wrapping to counter 0 (which would reuse keystream).
    @Test("Counter overflow is a typed error, not a wrap")
    func counterOverflow() throws {
        let cipher = try ChaCha20(key: Self.sequentialKey, nonce: [UInt8](repeating: 0, count: 12), counter: .max)
        let lastBlock = try keystream(cipher, count: 64)
        #expect(lastBlock.count == 64)
        var oneMore: [UInt8] = [0x42]
        #expect(throws: CryptoError.keystreamExhausted) { try cipher.xor(&oneMore) }
        #expect(oneMore == [0x42])
        var nothing: [UInt8] = []
        try cipher.xor(&nothing)
    }

    /// A request that would cross the end of the counter range is refused whole: no byte changes, no keystream is
    /// consumed, so a shorter request still gets the next bytes.
    @Test("A refused request consumes nothing")
    func refusedRequestIsAtomic() throws {
        let nonce = [UInt8](repeating: 7, count: 12)
        let reference = try keystream(ChaCha20(key: Self.sequentialKey, nonce: nonce, counter: .max - 1), count: 128)
        let cipher = try ChaCha20(key: Self.sequentialKey, nonce: nonce, counter: .max - 1)
        #expect(try keystream(cipher, count: 10) == Array(reference[0..<10]))
        var tooLong = [UInt8](repeating: 0xAB, count: 119)
        #expect(throws: CryptoError.keystreamExhausted) { try cipher.xor(&tooLong) }
        #expect(tooLong == [UInt8](repeating: 0xAB, count: 119))
        #expect(try keystream(cipher, count: 118) == Array(reference[10..<128]))
    }

    @Test("Key other than 32 bytes is refused", arguments: [0, 16, 31, 33, 64])
    func invalidKey(length: Int) {
        #expect(throws: CryptoError.invalidKeyLength) {
            _ = try ChaCha20(key: [UInt8](repeating: 0, count: length), nonce: [UInt8](repeating: 0, count: 12), counter: 0)
        }
    }

    /// RFC 8439 §2.3: the nonce is 96 bits (the original 64-bit-nonce ChaCha is not this cipher).
    @Test("Nonce other than 12 bytes is refused", arguments: [0, 8, 11, 13, 16])
    func invalidNonce(length: Int) {
        #expect(throws: CryptoError.invalidNonceLength) {
            _ = try ChaCha20(key: [UInt8](repeating: 0, count: 32), nonce: [UInt8](repeating: 0, count: length), counter: 0)
        }
    }
}

/// The next `count` keystream bytes of a cipher: the XOR of that many zero bytes.
func keystream(_ cipher: some KeystreamCipher, count: Int) throws(CryptoError) -> [UInt8] {
    var bytes = [UInt8](repeating: 0, count: count)
    try cipher.xor(&bytes)
    return bytes
}
