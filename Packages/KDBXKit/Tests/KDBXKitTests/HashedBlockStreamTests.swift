// SPDX-License-Identifier: MPL-2.0
import Testing
@testable import KDBXKit

/// KDBX 3.1 hashed block stream (docs/specs/README.md §1.8: "a data block was authenticated by verifying a SHA-256 hash
/// of the block after decrypting it"; byte layout from docs/specs/derived/KEEFORGE-132966f.md §G1.4, KDBX-NOTES G1):
/// block = UInt32 LE index ‖ SHA-256(data) ‖ Int32 LE size ‖ data, indices 0, 1, 2…; the stream ends with a block of
/// size 0 whose hash field is 32 zero bytes.
@Suite("Hashed block stream (KDBX 3.1)")
struct HashedBlockStreamTests {
    private typealias Backend = PlatformCrypto

    /// Bytes of the index, hash and size fields before each block's data.
    static let framing = 40

    /// The stream for `data` in blocks of `blockSize` bytes, then the final empty block. Test-only: Kadbix never
    /// writes KDBX 3.1 (KDBX-NOTES G1, read-only support).
    static func encode(_ data: [UInt8], blockSize: Int) -> [UInt8] {
        var output = [UInt8]()
        var index: UInt32 = 0
        var start = 0
        while start < data.count {
            let block = Array(data[start..<min(start + blockSize, data.count)])
            output.appendLittleEndian(index)
            output += Backend.sha256(block)
            output.appendLittleEndian(Int32(block.count))
            output += block
            start += block.count
            index += 1
        }
        output.appendLittleEndian(index)
        output += [UInt8](repeating: 0, count: 32)
        output.appendLittleEndian(Int32(0))
        return output
    }

    /// Synthetic payload of `count` bytes (a formula).
    static func payload(_ count: Int) -> [UInt8] {
        (0..<count).map { UInt8(truncatingIfNeeded: $0 &* 29 &+ 3) }
    }

    static func decodeError(_ bytes: [UInt8]) -> HashedBlockStreamError? {
        do {
            _ = try HashedBlockStream.decode(bytes, shouldCancel: { false })
            return nil
        } catch {
            return error
        }
    }

    @Test("Round trip with several blocks, an exact multiple, one byte, and nothing", arguments: [0, 1, 100, 256, 1000])
    func roundTrip(count: Int) throws {
        let data = Self.payload(count)
        let encoded = Self.encode(data, blockSize: 128)
        #expect(encoded.count == count + Self.framing * ((count + 127) / 128 + 1))
        #expect(try HashedBlockStream.decode(encoded, shouldCancel: { false }) == data)
    }

    @Test("A slice that does not start at index 0 decodes the same")
    func slice() throws {
        let data = Self.payload(300)
        let padded = [0xEE] + Self.encode(data, blockSize: 128) + [0xEE]
        #expect(try HashedBlockStream.decode(padded[1..<(padded.count - 1)], shouldCancel: { false }) == data)
    }

    @Test("A flipped bit in a block's hash or data fails that block's hash check")
    func tampering() throws {
        let encoded = Self.encode(Self.payload(200), blockSize: 128)
        // Block 0: [0, 168), data from 40; block 1 (72 bytes): [168, 280), data from 208; final block: [280, 320).
        for (offset, index) in [(4, 0), (35, 0), (40, 0), (167, 0), (172, 1), (208, 1), (279, 1), (284, 2), (315, 2)] {
            var tampered = encoded
            tampered[offset] ^= 0x01
            #expect(Self.decodeError(tampered) == .hashMismatch(blockIndex: UInt64(index)), "offset \(offset)")
        }
    }

    @Test("A wrong index, a swapped pair of blocks: unexpectedIndex")
    func indices() throws {
        let encoded = Self.encode(Self.payload(256), blockSize: 128)
        var wrongFirst = encoded
        wrongFirst[0] = 1
        #expect(Self.decodeError(wrongFirst) == .unexpectedIndex(expected: 0, found: 1))
        // Blocks are 168 bytes: swap blocks 0 and 1.
        let swapped = Array(encoded[168..<336] + encoded[0..<168] + encoded[336...])
        #expect(Self.decodeError(swapped) == .unexpectedIndex(expected: 0, found: 1))
        var wrongFinal = encoded
        wrongFinal[336] = 7
        #expect(Self.decodeError(wrongFinal) == .unexpectedIndex(expected: 2, found: 7))
    }

    @Test("The final block's hash must be 32 zero bytes, not the SHA-256 of nothing (derived G1.4)")
    func finalBlockHash() throws {
        var encoded = Self.encode([], blockSize: 128)
        encoded.replaceSubrange(4..<36, with: Backend.sha256([]))
        #expect(Self.decodeError(encoded) == .hashMismatch(blockIndex: 0))
    }

    @Test("No final empty block, bytes after it, a cut block, a negative or huge size: typed errors")
    func framing() throws {
        let encoded = Self.encode(Self.payload(200), blockSize: 128)
        #expect(Self.decodeError(Array(encoded.dropLast(40))) == .missingFinalBlock(blockIndex: 2))
        #expect(Self.decodeError([]) == .missingFinalBlock(blockIndex: 0))
        #expect(Self.decodeError(encoded + [0]) == .trailingBytes)
        #expect(Self.decodeError(Array(encoded.prefix(100))) == .truncated(blockIndex: 0))
        #expect(Self.decodeError(Array(encoded.prefix(3))) == .truncated(blockIndex: 0))
        #expect(Self.decodeError(Array(encoded.prefix(170))) == .truncated(blockIndex: 1))
        var negative = encoded
        negative[39] = 0x80
        #expect(Self.decodeError(negative) == .negativeBlockSize(blockIndex: 0))
        var huge = [UInt8](repeating: 0, count: 36)
        huge.appendLittleEndian(Int32.max)
        #expect(Self.decodeError(huge) == .truncated(blockIndex: 0))
    }

    @Test("shouldCancel is asked before each block: cancelled")
    func cancellation() throws {
        let encoded = Self.encode(Self.payload(300), blockSize: 128)
        #expect(throws: HashedBlockStreamError.cancelled) {
            try HashedBlockStream.decode(encoded, shouldCancel: { true })
        }
    }
}
