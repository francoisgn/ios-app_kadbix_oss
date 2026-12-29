// SPDX-License-Identifier: MPL-2.0
import Testing
@testable import KDBXKit

/// HMAC block stream (docs/specs/README.md §1.2, https://keepass.info/help/kb/kdbx.html "HMAC block stream"):
/// block i = HMAC-SHA-256(K_i, UInt64 LE i ‖ Int32 LE s ‖ M) ‖ s ‖ M, ended by an empty block (s = 0).
@Suite("HMAC block stream")
struct HMACBlockStreamTests {
    static func keys() throws -> KDBX4Keys {
        try KDBX4KeysTests.keys()
    }

    /// Synthetic payload of `count` bytes (a formula).
    static func payload(_ count: Int) -> [UInt8] {
        (0..<count).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ 7) }
    }

    static func decodeError(_ bytes: [UInt8]) throws -> HMACBlockStreamError? {
        let keys = try keys()
        do {
            _ = try HMACBlockStream.decode(bytes, keys: keys, shouldCancel: { false })
            return nil
        } catch {
            return error
        }
    }

    @Test("Round trip with several blocks, an exact multiple, one byte, and nothing", arguments: [0, 1, 100, 256, 1000])
    func roundTrip(count: Int) throws {
        let keys = try Self.keys()
        let data = Self.payload(count)
        let encoded = HMACBlockStream.encode(data, keys: keys, blockSize: 128)
        // Data blocks of at most 128 bytes, then the empty block: 36 bytes of framing each.
        let blocks = (count + 127) / 128 + 1
        #expect(encoded.count == count + 36 * blocks)
        #expect(try HMACBlockStream.decode(encoded, keys: keys, shouldCancel: { false }) == data)
    }

    @Test("The written layout is HMAC ‖ Int32 size ‖ data with the block key of its index")
    func layout() throws {
        let keys = try Self.keys()
        let data = Self.payload(10)
        let encoded = HMACBlockStream.encode(data, keys: keys, blockSize: 1 << 20)
        #expect(Array(encoded[0..<32]) == keys.blockHMAC(index: 0, data: data))
        #expect(Array(encoded[32..<36]) == [10, 0, 0, 0])
        #expect(Array(encoded[36..<46]) == data)
        #expect(Array(encoded[46..<78]) == keys.blockHMAC(index: 1, data: []))
        #expect(Array(encoded[78...]) == [0, 0, 0, 0])
    }

    @Test("A flipped bit anywhere in a block's HMAC, size or data fails that block's authentication")
    func tampering() throws {
        let keys = try Self.keys()
        let encoded = HMACBlockStream.encode(Self.payload(200), keys: keys, blockSize: 128)
        // Block 0: [0, 164); block 1 (72 bytes): [164, 272); final block: [272, 308).
        let offsets = [(0, 0), (31, 0), (32, 0), (40, 0), (163, 0), (164, 1), (200, 1), (271, 1), (272, 2), (303, 2), (304, 2)]
        for (offset, index) in offsets {
            var tampered = encoded
            tampered[offset] ^= 0x01
            let error = try Self.decodeError(tampered)
            // A flipped size bit may also make the block run past the end; both refuse before any byte is used.
            let expected: [HMACBlockStreamError] = [.authenticationFailed(blockIndex: UInt64(index)), .truncated(blockIndex: UInt64(index))]
            #expect(error.map(expected.contains) == true, "offset \(offset): \(String(describing: error))")
        }
    }

    @Test("Blocks are bound to their index: swapping two blocks fails")
    func reordering() throws {
        let keys = try Self.keys()
        let encoded = HMACBlockStream.encode(Self.payload(256), keys: keys, blockSize: 128)
        let swapped = Array(encoded[164..<328] + encoded[0..<164] + encoded[328...])
        #expect(try Self.decodeError(swapped) == .authenticationFailed(blockIndex: 0))
    }

    @Test("No final empty block, bytes after it, a cut block, a negative size: typed errors")
    func framing() throws {
        let keys = try Self.keys()
        let encoded = HMACBlockStream.encode(Self.payload(200), keys: keys, blockSize: 128)
        #expect(try Self.decodeError(Array(encoded.dropLast(36))) == .missingFinalBlock(blockIndex: 2))
        #expect(try Self.decodeError([]) == .missingFinalBlock(blockIndex: 0))
        #expect(try Self.decodeError(encoded + [0]) == .trailingBytes)
        #expect(try Self.decodeError(Array(encoded.prefix(100))) == .truncated(blockIndex: 0))
        #expect(try Self.decodeError(Array(encoded.prefix(20))) == .truncated(blockIndex: 0))
        #expect(try Self.decodeError(Array(encoded.prefix(166))) == .truncated(blockIndex: 1))
        var negative = encoded
        negative[35] = 0x80
        #expect(try Self.decodeError(negative) == .negativeBlockSize(blockIndex: 0))
    }

    @Test("shouldCancel is asked before each block: cancelled")
    func cancellation() throws {
        let keys = try Self.keys()
        let encoded = HMACBlockStream.encode(Self.payload(300), keys: keys, blockSize: 128)
        #expect(throws: HMACBlockStreamError.cancelled) {
            try HMACBlockStream.decode(encoded, keys: keys, shouldCancel: { true })
        }
    }

    @Test("A huge declared size is refused from the remaining length, before anything is allocated")
    func hugeSize() throws {
        var bytes = [UInt8](repeating: 0, count: 32)
        bytes.appendLittleEndian(Int32.max)
        #expect(try Self.decodeError(bytes) == .truncated(blockIndex: 0))
    }
}
