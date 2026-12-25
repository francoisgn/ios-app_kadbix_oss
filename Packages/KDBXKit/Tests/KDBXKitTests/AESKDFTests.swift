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

    /// The independent route for one 16-byte half: one AES block per round (one-block CBC, zero IV).
    private static func referenceHalf(_ half: [UInt8], seed: [UInt8], rounds: Int) throws -> [UInt8] {
        let zeroIV = [UInt8](repeating: 0, count: 16)
        var block = half
        for _ in 0..<rounds {
            block = try Backend.aes256CBCEncrypt(block, key: seed, iv: zeroIV, padding: .none)
        }
        return block
    }

    /// Each half on its own, then SHA-256 of the two in their original order.
    private static func reference(key: [UInt8], seed: [UInt8], rounds: Int) throws -> [UInt8] {
        try Backend.sha256(
            referenceHalf(Array(key[0..<16]), seed: seed, rounds: rounds)
                + referenceHalf(Array(key[16..<32]), seed: seed, rounds: rounds))
    }

    @Test("Matches the halves iterated one block at a time", arguments: [1, 2, 3, 10, 101])
    func matchesReference(rounds: Int) throws {
        let derived = try Backend.aesKDF(key: Self.compositeKey, seed: Self.seed, rounds: UInt64(rounds), shouldCancel: { false })
        #expect(derived.count == 32)
        #expect(derived != Backend.sha256(Self.compositeKey))
        #expect(derived == (try Self.reference(key: Self.compositeKey, seed: Self.seed, rounds: rounds)))
    }

    @Test("Zero rounds is SHA-256 of the key")
    func zeroRounds() throws {
        let derived = try Backend.aesKDF(key: Self.compositeKey, seed: Self.seed, rounds: 0, shouldCancel: { false })
        #expect(derived.count == 32)
        #expect(derived == Backend.sha256(Self.compositeKey))
    }

    @Test("Each output half is its own input half transformed, in place and unchained")
    func halvesIndependent() throws {
        let first = Array(Self.compositeKey[0..<16]), second = Array(Self.compositeKey[16..<32])
        #expect(first != second)
        var transformed = Self.compositeKey
        try Backend.aes256ECBEncrypt(&transformed, key: Self.seed, rounds: 5)
        #expect(Array(transformed[0..<16]) == (try Self.referenceHalf(first, seed: Self.seed, rounds: 5)))
        #expect(Array(transformed[16..<32]) == (try Self.referenceHalf(second, seed: Self.seed, rounds: 5)))
    }

    @Test("Refuses a key or a seed that is not 32 bytes")
    func invalidSizes() {
        #expect(throws: CryptoError.invalidDataLength) {
            try Backend.aesKDF(key: Array(Self.compositeKey.prefix(16)), seed: Self.seed, rounds: 1, shouldCancel: { false })
        }
        #expect(throws: CryptoError.invalidKeyLength) {
            try Backend.aesKDF(key: Self.compositeKey, seed: Array(Self.seed.prefix(31)), rounds: 1, shouldCancel: { false })
        }
    }
}
