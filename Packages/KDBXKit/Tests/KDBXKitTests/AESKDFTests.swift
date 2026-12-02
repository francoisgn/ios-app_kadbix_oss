// SPDX-License-Identifier: MPL-2.0
import Testing
@testable import KDBXKit

/// AES-KDF (docs/specs/KDBX-NOTES.md G2, fact in docs/specs/derived/KEEFORGE-132966f.md §G2).
/// No official vector exists; this checks self-consistency against an independent route (each 16-byte half
/// iterated through one-block AES-256-CBC with a zero IV, which is the bare block function, SP 800-38A §6.2).
/// Black-box check on KeePass-made files: LOT-008.
@Suite("AES-KDF")
struct AESKDFTests {
    private typealias Backend = PlatformCrypto
    private static let compositeKey = [UInt8](0..<32).map { $0 &* 7 &+ 3 }
    private static let seed = [UInt8](0..<32).map { 0xFF &- $0 }

    /// The independent route: each half on its own, one AES block per round, then SHA-256.
    private static func reference(key: [UInt8], seed: [UInt8], rounds: Int) throws -> [UInt8] {
        let zeroIV = [UInt8](repeating: 0, count: 16)
        var halves = [Array(key[0..<16]), Array(key[16..<32])]
        for index in halves.indices {
            for _ in 0..<rounds {
                halves[index] = try Backend.aes256CBCEncrypt(halves[index], key: seed, iv: zeroIV, padding: .none)
            }
        }
        return Backend.sha256(halves[0] + halves[1])
    }

    @Test("Matches the halves iterated one block at a time", arguments: [1, 2, 3, 10, 101])
    func matchesReference(rounds: Int) throws {
        let derived = try Backend.aesKDF(key: Self.compositeKey, seed: Self.seed, rounds: UInt64(rounds))
        #expect(derived.count == 32)
        #expect(derived != Backend.sha256(Self.compositeKey))
        #expect(derived == (try Self.reference(key: Self.compositeKey, seed: Self.seed, rounds: rounds)))
    }

    @Test("Zero rounds is SHA-256 of the key")
    func zeroRounds() throws {
        let derived = try Backend.aesKDF(key: Self.compositeKey, seed: Self.seed, rounds: 0)
        #expect(derived.count == 32)
        #expect(derived == Backend.sha256(Self.compositeKey))
    }

    @Test("The halves are not chained: swapping them swaps the transformed halves")
    func halvesIndependent() throws {
        let swapped = Array(Self.compositeKey[16..<32] + Self.compositeKey[0..<16])
        var forward = Self.compositeKey, backward = swapped
        try Backend.aes256ECBEncrypt(&forward, key: Self.seed, rounds: 5)
        try Backend.aes256ECBEncrypt(&backward, key: Self.seed, rounds: 5)
        #expect(forward != Self.compositeKey)
        #expect(Array(forward[0..<16]) == Array(backward[16..<32]))
        #expect(Array(forward[16..<32]) == Array(backward[0..<16]))
        #expect(try Backend.aesKDF(key: swapped, seed: Self.seed, rounds: 5) == Backend.sha256(backward))
    }

    @Test("Refuses a key or a seed that is not 32 bytes")
    func invalidSizes() {
        #expect(throws: CryptoError.invalidDataLength) {
            try Backend.aesKDF(key: Array(Self.compositeKey.prefix(16)), seed: Self.seed, rounds: 1)
        }
        #expect(throws: CryptoError.invalidKeyLength) {
            try Backend.aesKDF(key: Self.compositeKey, seed: Array(Self.seed.prefix(31)), rounds: 1)
        }
    }
}
