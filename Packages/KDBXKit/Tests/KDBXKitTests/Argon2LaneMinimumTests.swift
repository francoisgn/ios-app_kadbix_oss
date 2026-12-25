// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import KDBXKit

/// Argon2 with fewer than 8 KiB per lane, which RFC 9106 §3.1 forbids and KeePass 2.62 writes (KDBX-NOTES G16, #57,
/// LOT-005b): Argon2d read as KeePass computes it, Argon2id refused until KeePass Argon2id tags exist.
@Suite("Argon2 below 8 KiB per lane")
struct Argon2LaneMinimumTests {
    private static func argon2(
        variant: Argon2Variant = .argon2id, memoryBytes: UInt64, parallelism: UInt32,
        ceiling: UInt64 = Argon2Parameters.maximumMemoryBytes
    ) throws(Argon2Error) -> Argon2Parameters {
        try Argon2Parameters(
            variant: variant, version: 0x13, salt: [UInt8](repeating: 7, count: 32), iterations: 2,
            memoryBytes: memoryBytes, parallelism: parallelism, memoryCeilingBytes: ceiling)
    }

    /// Fixtures/vectors/keepass-2.62.json, group "argon2": tags returned by KeePass 2.62's `Argon2Kdf.Transform`
    /// (black box, `generate.exe argon2`, Fixtures/keepass-2.62/MANIFEST.md): three inputs with m < 8p, which the
    /// `argon2` CLI and RFC 9106 §3.1 refuse, and a valid control (16 KiB, p = 2).
    static let keePassVectors = TestVectors.load("keepass-2.62").filter { $0.string("group") == "argon2" }

    @Test("The KeePass 2.62 Argon2 records hold three inputs below the lane minimum and one control")
    func keePassVectorFileLoads() {
        #expect(Self.keePassVectors.count == 4)
        let below = Self.keePassVectors.filter { $0.int("memoryKiB") < 8 * $0.int("parallelism") }
        #expect(below.count == 3)
    }

    @Test("KDBX entry point derives KeePass 2.62's tags, m < 8p included (KDBX-NOTES G16)", arguments: keePassVectors)
    func keePassTags(vector: TestVector) throws {
        #expect(vector.string("type") == "d")
        let version = try #require(UInt32(vector.string("version").dropFirst(2), radix: 16))
        let parameters = try Argon2Parameters(
            variant: .argon2d, version: version, salt: Array(vector.string("salt").utf8),
            iterations: UInt64(vector.int("iterations")), memoryBytes: UInt64(vector.int("memoryKiB")) * 1024,
            parallelism: UInt32(vector.int("parallelism")), memoryCeilingBytes: Argon2Parameters.maximumMemoryBytes)
        #expect(try parameters.deriveKey(from: Array(vector.string("password").utf8), shouldCancel: { false }) == vector.hex("tag"))
    }

    /// KeePass's tags equal H_0 with the stated m and a matrix of 8p blocks when m < 8p (KDBX-NOTES G16); for m ≥ 8p,
    /// m' = 4p·floor(m / 4p) ≥ 8p, so the matrix is max(m', 8p) blocks in every case.
    @Test(
        "Below 8 KiB per lane the matrix is 8p blocks (KDBX-NOTES G16)",
        arguments: [(UInt64(8), UInt32(2), UInt64(16)), (8, 4, 32), (15, 2, 16), (8, 1, 8), (16, 2, 16), (17, 2, 16)])
    func laneMinimumMatrix(memoryKiB: UInt64, parallelism: UInt32, blocks: UInt64) throws {
        let parameters = try Self.argon2(variant: .argon2d, memoryBytes: memoryKiB * 1024, parallelism: parallelism)
        #expect(parameters.memoryKiB == UInt32(memoryKiB)) // H_0 keeps the stated m
        #expect(parameters.requiredMemoryBytes == blocks * 1024)
    }

    @Test("The ceiling applies to the 8p blocks, not to the stated m (lesson K1)")
    func laneMinimumCeiling() {
        // M = 8 KiB with the largest P would otherwise allocate 8 · 0xFFFFFF KiB (128 GiB) from a 8 KiB setting.
        let required = 8 * UInt64(0x00FF_FFFF) * 1024
        #expect(throws: Argon2Error.memoryAboveCeiling(
            requiredBytes: required, ceilingBytes: Argon2Parameters.maximumMemoryBytes)) {
            try Self.argon2(variant: .argon2d, memoryBytes: 8192, parallelism: 0x00FF_FFFF)
        }
        #expect(throws: Argon2Error.memoryAboveCeiling(requiredBytes: 32 * 1024, ceilingBytes: 16 * 1024)) {
            try Self.argon2(variant: .argon2d, memoryBytes: 8192, parallelism: 4, ceiling: 16 * 1024)
        }
    }

    /// Argon2id's address blocks carry m' (RFC 9106 §3.4.1.2), so 8p blocks there is a further guess; every KeePass tag
    /// and fixture below 8p is Argon2d (KDBX-NOTES G16). Refused until KeePass Argon2id tags exist.
    @Test(
        "Argon2id below 8 KiB per lane stays refused, Argon2d is accepted (KDBX-NOTES G16)",
        arguments: [(UInt64(8), UInt32(2)), (8, 4), (15, 2)])
    func argon2idBelowLaneMinimum(memoryKiB: UInt64, parallelism: UInt32) throws {
        #expect(throws: Argon2Error.memoryBelowLaneMinimum(memoryKiB: memoryKiB, parallelism: parallelism)) {
            try Self.argon2(memoryBytes: memoryKiB * 1024, parallelism: parallelism)
        }
        let argon2d = try Self.argon2(variant: .argon2d, memoryBytes: memoryKiB * 1024, parallelism: parallelism)
        #expect(argon2d.requiredMemoryBytes == 8 * UInt64(parallelism) * 1024)
        // Argon2id at exactly 8p is RFC 9106 territory and accepted.
        #expect(try Self.argon2(memoryBytes: 8 * UInt64(parallelism) * 1024, parallelism: parallelism).memoryKiB
            == 8 * parallelism)
    }

    @Test("The lane guard comes before the ceiling: Argon2id below 8p is unsupported, not too large")
    func laneGuardBeforeCeiling() {
        #expect(throws: Argon2Error.memoryBelowLaneMinimum(memoryKiB: 8, parallelism: 0x00FF_FFFF)) {
            try Self.argon2(memoryBytes: 8192, parallelism: 0x00FF_FFFF, ceiling: 1024)
        }
    }

    @Test("The core refuses the data-independent types below 8p, before allocating", arguments: [Argon2Type.argon2i, .argon2id])
    func coreRefusesIndependentBelowLanes(type: Argon2Type) {
        #expect(throws: Argon2Error.memoryBelowLaneMinimum(memoryKiB: 8, parallelism: 2)) {
            try Argon2.hash(
                password: [], salt: [UInt8](repeating: 0, count: 8), secret: [], associatedData: [], iterations: 1,
                memoryKiB: 8, parallelism: 2, tagLength: 32, version: .v13, type: type, shouldCancel: { false })
        }
    }
}
