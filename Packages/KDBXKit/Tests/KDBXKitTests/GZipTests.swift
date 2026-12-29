// SPDX-License-Identifier: MPL-2.0
import Testing
@testable import KDBXKit

/// GZip (RFC 1952) through the system zlib, KDBX compression flag 1 (docs/specs/README.md §1.2). Black-box vectors:
/// Fixtures/vectors/gzip.json, written by Python's gzip module (generate-gzip.py).
@Suite("GZip")
struct GZipTests {
    static let vectors = TestVectors.load("gzip")
    static let unlimited = Int.max

    static func vector(_ id: String) throws -> TestVector {
        try #require(vectors.first { $0.string("id") == id }, "no vector \(id)")
    }

    static func error(_ input: [UInt8], ceiling: Int = unlimited) -> GZipError? {
        do {
            _ = try GZip.decompress(input, maximumOutputBytes: ceiling, shouldCancel: { false })
            return nil
        } catch {
            return error
        }
    }

    @Test("The vectors file holds 3 members")
    func vectorCount() {
        #expect(Self.vectors.count == 3)
    }

    @Test("Python-written members decompress to their text, two concatenated members too (RFC 1952 §2.2)", arguments: [
        "text", "empty", "two-members"
    ])
    func pythonVectors(id: String) throws {
        let vector = try Self.vector(id)
        let output = try GZip.decompress(vector.hex("hex"), maximumOutputBytes: Self.unlimited, shouldCancel: { false })
        #expect(output == Array(utf8: vector.string("text")))
    }

    @Test("Round trip through compress, from empty to several output chunks", arguments: [0, 1, 70_000, 3 << 20])
    func roundTrip(count: Int) throws {
        let data = (0..<count).map { UInt8(truncatingIfNeeded: ($0 &* 7919) >> 3) }
        let compressed = try GZip.compress(data)
        #expect(Array(compressed.prefix(2)) == [0x1F, 0x8B])
        #expect(try GZip.decompress(compressed, maximumOutputBytes: Self.unlimited, shouldCancel: { false }) == data)
    }

    @Test("Output exactly at the ceiling passes; one byte more is refused")
    func ceilingBoundary() throws {
        let data = [UInt8](repeating: 0x41, count: 100_000)
        let compressed = try GZip.compress(data)
        #expect(try GZip.decompress(compressed, maximumOutputBytes: 100_000, shouldCancel: { false }) == data)
        #expect(Self.error(compressed, ceiling: 99_999) == .outputAboveCeiling(99_999))
    }

    @Test("Growth never reserves more than the ceiling (no doubling past it)")
    func capacityBoundedByCeiling() throws {
        let data = [UInt8](repeating: 0x42, count: 300_000)
        let output = try GZip.decompress(GZip.compress(data), maximumOutputBytes: 300_000, shouldCancel: { false })
        #expect(output == data)
        // Doubling from 64 KiB would reach 512 KiB; the cap keeps the request at the ceiling. The allocator may round it
        // up (Darwin's malloc size classes gave 311 264 for 300 000 in CI), so allow 1/8 slack: still far below doubling.
        #expect(output.capacity <= 300_000 + 300_000 / 8)
    }

    @Test("shouldCancel is asked for each output chunk: cancelled")
    func cancellation() throws {
        let compressed = try GZip.compress([UInt8](repeating: 1, count: 1 << 20))
        #expect(throws: GZipError.cancelled) {
            try GZip.decompress(compressed, maximumOutputBytes: .max, shouldCancel: { true })
        }
    }

    @Test("A compression bomb (64 MiB of zeros, ~64 KiB compressed) stops at the ceiling")
    func bomb() throws {
        let compressed = try GZip.compress([UInt8](repeating: 0, count: 64 << 20))
        #expect(compressed.count < 1 << 20)
        #expect(Self.error(compressed, ceiling: 1 << 20) == .outputAboveCeiling(1 << 20))
    }

    @Test("Corrupted, truncated, empty or non-GZip input: typed errors, never a crash")
    func malformed() throws {
        let valid = try Self.vector("text").hex("hex")
        #expect(Self.error([]) == .truncated)
        #expect(Self.error(Array(valid.dropLast(10))) == .truncated)
        #expect(Self.error(Array(valid.prefix(5))) == .truncated)
        #expect(Self.error(Array(utf8: "<KeePassFile>")) == .corrupted)
        var badCRC = valid
        badCRC[badCRC.count - 6] ^= 0xFF
        #expect(Self.error(badCRC) == .corrupted)
        var badData = valid
        badData[12] ^= 0xFF
        #expect(Self.error(badData) != nil)
        #expect(Self.error(valid + [0x00, 0x01]) != nil)
    }
}
