// SPDX-License-Identifier: MPL-2.0
import Testing
@testable import KDBXKit

/// BLAKE2b (RFC 7693), the hash H that Argon2 is built on (RFC 9106 §3.2).
/// Vectors: Fixtures/vectors/argon2-blake2b.json (RFC 7693 Appendices A and E, Python hashlib black box).
@Suite("BLAKE2b")
struct BLAKE2bTests {
    static let vectors = TestVectors.load("argon2-blake2b")
    static let digestVectors = vectors.filter { $0.string("group") == "blake2b" }

    @Test("The vector file holds RFC 7693 Appendix A, Appendix E and 6 hashlib vectors")
    func vectorFileLoads() {
        #expect(Self.digestVectors.count == 7)
        #expect(Self.digestVectors.contains { $0.string("id") == "rfc7693-A-abc" })
        #expect(Self.vectors.contains { $0.string("group") == "blake2b-selftest" })
    }

    @Test("Digest vectors: RFC 7693 Appendix A and Python hashlib (black box)", arguments: digestVectors)
    func digest(vector: TestVector) throws {
        #expect(try BLAKE2b.hash(vector.hex("input"), outputLength: vector.int("outputLength"), key: vector.hex("key"))
            == vector.hex("digest"))
    }

    /// The deterministic sequence of RFC 7693 Appendix E (`selftest_seq`, a Fibonacci generator).
    private static func selfTestSequence(length: Int, seed: UInt32) -> [UInt8] {
        var older: UInt32 = 0xDEAD_4BAD &* seed
        var newer: UInt32 = 1
        return (0..<length).map { _ in
            let sum = older &+ newer
            older = newer
            newer = sum
            return UInt8(truncatingIfNeeded: sum >> 24)
        }
    }

    /// RFC 7693 Appendix E `blake2b_selftest`: keyed and unkeyed hashes of every output length (20, 32, 48, 64) and
    /// input length (0, 3, 128, 129, 255, 1024), all fed to a BLAKE2b-256 whose digest is the published grand hash.
    @Test("RFC 7693 Appendix E: self-test grand hash")
    func appendixESelfTest() throws {
        let expected = try #require(Self.vectors.first { $0.string("group") == "blake2b-selftest" }).hex("digest")
        var grand = try BLAKE2b(outputLength: 32)
        for outputLength in [20, 32, 48, 64] {
            for inputLength in [0, 3, 128, 129, 255, 1024] {
                let input = Self.selfTestSequence(length: inputLength, seed: UInt32(inputLength))
                grand.update(try BLAKE2b.hash(input, outputLength: outputLength))
                let key = Self.selfTestSequence(length: outputLength, seed: UInt32(outputLength))
                grand.update(try BLAKE2b.hash(input, outputLength: outputLength, key: key))
            }
        }
        #expect(expected.count == 32)
        #expect(grand.finalize() == expected)
    }

    @Test("Incremental updates in any split equal one-shot hashing")
    func incrementalSplits() throws {
        let input = (0..<777).map { UInt8($0 % 251) }
        let oneShot = try BLAKE2b.hash(input)
        for split in [0, 1, 127, 128, 129, 256, 776, 777] {
            var hasher = try BLAKE2b(outputLength: 64)
            hasher.update(input[..<split])
            hasher.update(input[split...])
            #expect(hasher.finalize() == oneShot, "split at \(split)")
        }
    }

    @Test("Refuses an output length outside 1...64 and a key longer than 64 bytes (RFC 7693 §2.1)")
    func refusesInvalidParameters() {
        #expect(throws: CryptoError.invalidDataLength) { try BLAKE2b(outputLength: 0) }
        #expect(throws: CryptoError.invalidDataLength) { try BLAKE2b(outputLength: 65) }
        #expect(throws: CryptoError.invalidKeyLength) {
            try BLAKE2b(outputLength: 64, key: [UInt8](repeating: 1, count: 65))
        }
    }
}
