// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import KDBXKit

/// KDBX 4 key schedule (docs/specs/README.md §1.2, https://keepass.info/help/kb/kdbx.html "Key computation" and
/// "HMAC block stream"). Expected values are data in Fixtures/vectors/kdbx4-keys.json, computed with Python's
/// hashlib/hmac by generate-kdbx4-keys.py from synthetic inputs.
@Suite("KDBX 4 key schedule")
struct KDBX4KeysTests {
    static let vectors = TestVectors.load("kdbx4-keys")

    static func vector(_ id: String) throws -> TestVector {
        try #require(vectors.first { $0.string("id") == id }, "no vector \(id)")
    }

    static func keys() throws -> KDBX4Keys {
        let inputs = try vector("inputs")
        return KDBX4Keys(seed: inputs.hex("masterSeed"), transformedKey: inputs.hex("transformedKey"))
    }

    @Test("The vectors file holds the inputs, 3 derived keys and 3 block keys with their HMACs")
    func vectorCount() {
        #expect(Self.vectors.count == 10)
    }

    @Test("Cipher key = SHA-256(S ‖ T), HMAC base = SHA-512(S ‖ T ‖ 0x01)")
    func cipherKeyAndBase() throws {
        let keys = try Self.keys()
        #expect(keys.cipherKey == (try Self.vector("cipher-key")).hex("hex"))
        #expect(keys.hmacBase == (try Self.vector("hmac-base")).hex("hex"))
    }

    @Test("Header HMAC key = SHA-512(0xFFFFFFFFFFFFFFFF ‖ base)")
    func headerKey() throws {
        #expect(try Self.keys().headerHMACKey() == (try Self.vector("header-hmac-key")).hex("hex"))
    }

    @Test("Block key = SHA-512(UInt64 LE i ‖ base); block HMAC covers i ‖ Int32 size ‖ data", arguments: [
        UInt64(0), 1, 0x0102_0304_0506_0708
    ])
    func blockKeys(index: UInt64) throws {
        let keys = try Self.keys()
        #expect(keys.blockHMACKey(index: index) == (try Self.vector("block-key-\(index)")).hex("hex"))
        let block = try Self.vector("block-hmac-\(index)")
        #expect(keys.blockHMAC(index: index, data: Array(utf8: block.string("text"))) == block.hex("hex"))
    }
}
