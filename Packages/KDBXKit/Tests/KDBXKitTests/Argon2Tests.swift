// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import KDBXKit

/// Argon2 (RFC 9106) and its KDBX parameters (docs/specs/README.md §1.2, KDBX-NOTES G13, G16).
@Suite("Argon2")
struct Argon2Tests {
    /// Fixtures/vectors/argon2-blake2b.json: RFC 9106 §5 vectors and H' values (each with its source).
    static let vectors = TestVectors.load("argon2-blake2b")

    @Test("The vector file holds the H' values and the three RFC 9106 §5 vectors")
    func vectorFileLoads() {
        #expect(Self.vectors.filter { $0.string("group") == "hprime" }.count == 5)
        #expect(Self.vectors.filter { $0.string("group") == "argon2" }.count == 3)
    }

    // MARK: - Variable-length hash H' (RFC 9106 §3.3)

    /// Expected values: Figure 8 of RFC 9106 §3.3 evaluated with Python 3 `hashlib.blake2b` (independent route);
    /// input A = bytes 0..49. The 1024-byte output is compared through its SHA-256.
    @Test(
        "H' matches RFC 9106 Figure 8 on both sides of the 64-byte boundary",
        arguments: vectors.filter { $0.string("group") == "hprime" })
    func variableLengthHash(vector: TestVector) {
        #expect(Argon2.variableLengthHash(vector.hex("input"), length: vector.int("outputLength"))
            == vector.hex("digest"))
    }

    @Test("H' of 1024 bytes (the size of a memory block)")
    func variableLengthHashBlock() throws {
        let vector = try #require(Self.vectors.first { $0.string("group") == "hprime-sha256" })
        let output = Argon2.variableLengthHash(vector.hex("input"), length: vector.int("outputLength"))
        #expect(output.count == 1024)
        #expect(PlatformCrypto.sha256(output) == vector.hex("digest"))
    }

    // MARK: - RFC 9106 §5 test vectors (version 0x13, with secret and associated data)

    @Test("RFC 9106 §5 test vectors", arguments: vectors.filter { $0.string("group") == "argon2" })
    func rfcVectors(vector: TestVector) throws {
        let types: [String: Argon2Type] = ["argon2d": .argon2d, "argon2i": .argon2i, "argon2id": .argon2id]
        let type = try #require(types[vector.string("type")])
        let version = try #require(UInt32(vector.string("version"), radix: 16).flatMap(Argon2Version.init(rawValue:)))
        let output = try Argon2.hash(
            password: vector.hex("password"), salt: vector.hex("salt"), secret: vector.hex("secret"),
            associatedData: vector.hex("associatedData"), iterations: UInt32(vector.int("iterations")),
            memoryKiB: UInt32(vector.int("memoryKiB")), parallelism: UInt32(vector.int("parallelism")),
            tagLength: vector.int("tagLength"), version: version, type: type)
        #expect(output == vector.hex("tag"))
    }

    // MARK: - Black-box vectors from the `argon2` CLI (Fixtures/argon2-cli, command in generate.sh)

    struct CLIVector: Sendable, CustomTestStringConvertible {
        let type: Argon2Type
        let version: Argon2Version
        let iterations: UInt32
        let memoryKiB: UInt32
        let parallelism: UInt32
        let tagLength: Int
        let password: [UInt8]
        let salt: [UInt8]
        let tag: [UInt8]
        let line: String
        var testDescription: String { line }
    }

    static let cliVectors: [CLIVector] = {
        guard let url = Bundle.module.url(forResource: "Fixtures/argon2-cli/vectors", withExtension: "tsv"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").filter { !$0.hasPrefix("#") }.compactMap { line in
            let fields = line.split(separator: "\t").map(String.init)
            guard fields.count == 9,
                  let type = ["d": Argon2Type.argon2d, "id": Argon2Type.argon2id][fields[0]],
                  let version = UInt32(fields[1], radix: 16).flatMap(Argon2Version.init(rawValue:)),
                  let iterations = UInt32(fields[2]), let memoryKiB = UInt32(fields[3]),
                  let parallelism = UInt32(fields[4]), let tagLength = Int(fields[5]) else { return nil }
            return CLIVector(
                type: type, version: version, iterations: iterations, memoryKiB: memoryKiB,
                parallelism: parallelism, tagLength: tagLength, password: Array(fields[6].utf8),
                salt: Array(fields[7].utf8), tag: [UInt8](hex: fields[8]),
                line: fields[..<8].joined(separator: " "))
        }
    }()

    @Test("The CLI vector file is complete")
    func cliVectorFileLoads() {
        #expect(Self.cliVectors.count == 10)
        #expect(Self.cliVectors.contains { $0.version == .v10 && $0.type == .argon2d })
        #expect(Self.cliVectors.contains { $0.version == .v10 && $0.type == .argon2id })
    }

    @Test("Black-box vectors from the argon2 CLI (versions 0x10 and 0x13)", arguments: cliVectors)
    func matchesCLI(vector: CLIVector) throws {
        let output = try Argon2.hash(
            password: vector.password, salt: vector.salt, secret: [], associatedData: [],
            iterations: vector.iterations, memoryKiB: vector.memoryKiB, parallelism: vector.parallelism,
            tagLength: vector.tagLength, version: vector.version, type: vector.type)
        #expect(output == vector.tag)
    }

    @Test("KDBX entry point derives the CLI's 32-byte tags", arguments: cliVectors.filter { $0.tagLength == 32 })
    func kdbxDerivation(vector: CLIVector) throws {
        let parameters = try Argon2Parameters(
            variant: vector.type == .argon2d ? .argon2d : .argon2id, version: vector.version.rawValue, salt: vector.salt,
            iterations: UInt64(vector.iterations), memoryBytes: UInt64(vector.memoryKiB) * 1024,
            parallelism: vector.parallelism)
        #expect(try parameters.deriveKey(from: vector.password) == vector.tag)
    }

    // MARK: - KDBX parameter validation (docs/specs/README.md §1.2, KDBX-NOTES G13, G16)

    private static func parameters(
        version: UInt32 = 0x13, saltLength: Int = 32, iterations: UInt64 = 2, memoryBytes: UInt64 = 1 << 20,
        parallelism: UInt32 = 2, ceiling: UInt64 = Argon2Parameters.maximumMemoryBytes
    ) throws(Argon2Error) -> Argon2Parameters {
        try Argon2Parameters(
            variant: .argon2id, version: version, salt: [UInt8](repeating: 7, count: saltLength),
            iterations: iterations, memoryBytes: memoryBytes, parallelism: parallelism, memoryCeilingBytes: ceiling)
    }

    @Test("Accepts the extremes the KDBX specification allows, with the default ceiling (lessons K1, K9)")
    func acceptsSpecificationExtremes() throws {
        let largest = try Self.parameters(
            version: 0x10, saltLength: 8, iterations: 0xFFFF_FFFF, memoryBytes: 0x7FFF_FC00, parallelism: 1)
        #expect(largest.memoryKiB == 0x1F_FFFF)
        #expect(largest.requiredMemoryBytes == 0x7FFF_F000) // m' = 4·floor(0x1FFFFF / 4) KiB
        let smallest = try Self.parameters(iterations: 1, memoryBytes: 8192, parallelism: 1)
        #expect(smallest.memoryKiB == 8)
        #expect(try Self.parameters(memoryBytes: 0x7FFF_FC00, parallelism: 0x00FF_FFFF / 64).parallelism == 262_143)
    }

    @Test("Required memory is m' blocks: m rounded down to a multiple of 4p KiB (RFC 9106 §3.2)")
    func requiredMemoryRoundsDown() throws {
        #expect(try Self.parameters(memoryBytes: 100 * 1024, parallelism: 3).requiredMemoryBytes == 96 * 1024)
    }

    @Test("Refuses an unknown version")
    func refusesVersion() {
        #expect(throws: Argon2Error.unsupportedVersion(0x12)) { try Self.parameters(version: 0x12) }
    }

    @Test("Refuses a salt shorter than 8 bytes")
    func refusesShortSalt() {
        #expect(throws: Argon2Error.saltLengthOutOfRange(7)) { try Self.parameters(saltLength: 7) }
    }

    @Test("Refuses iterations outside 1...0xFFFFFFFF", arguments: [UInt64(0), 0x1_0000_0000])
    func refusesIterations(iterations: UInt64) {
        #expect(throws: Argon2Error.iterationsOutOfRange(iterations)) { try Self.parameters(iterations: iterations) }
    }

    @Test("Refuses memory outside 8192...0x7FFFFFFF bytes", arguments: [UInt64(0), 7168, 0x8000_0000, .max])
    func refusesMemoryRange(memoryBytes: UInt64) {
        #expect(throws: Argon2Error.memoryOutOfRange(memoryBytes)) { try Self.parameters(memoryBytes: memoryBytes) }
    }

    @Test("Refuses memory that is not a whole number of KiB (KDBX-NOTES G13)")
    func refusesMemoryNotKiB() {
        #expect(throws: Argon2Error.memoryNotMultipleOfKiB(8193)) { try Self.parameters(memoryBytes: 8193) }
    }

    @Test("Refuses parallelism outside 1...0x00FFFFFF", arguments: [UInt32(0), 0x0100_0000])
    func refusesParallelism(parallelism: UInt32) {
        #expect(throws: Argon2Error.parallelismOutOfRange(parallelism)) {
            try Self.parameters(parallelism: parallelism)
        }
    }

    // MARK: - Fewer than 8 KiB per lane, as KeePass 2.62 computes it (KDBX-NOTES G16, #57, lesson K9)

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
            parallelism: UInt32(vector.int("parallelism")))
        #expect(try parameters.deriveKey(from: Array(vector.string("password").utf8)) == vector.hex("tag"))
    }

    /// KeePass's tags equal H_0 with the stated m and a matrix of 8p blocks when m < 8p (KDBX-NOTES G16); for m ≥ 8p,
    /// m' = 4p·floor(m / 4p) ≥ 8p, so the matrix is max(m', 8p) blocks in every case.
    @Test(
        "Below 8 KiB per lane the matrix is 8p blocks (KDBX-NOTES G16)",
        arguments: [(UInt64(8), UInt32(2), UInt64(16)), (8, 4, 32), (15, 2, 16), (8, 1, 8), (16, 2, 16), (17, 2, 16)])
    func laneMinimumMatrix(memoryKiB: UInt64, parallelism: UInt32, blocks: UInt64) throws {
        let parameters = try Self.parameters(memoryBytes: memoryKiB * 1024, parallelism: parallelism)
        #expect(parameters.memoryKiB == UInt32(memoryKiB)) // H_0 keeps the stated m
        #expect(parameters.requiredMemoryBytes == blocks * 1024)
    }

    @Test("The ceiling applies to the 8p blocks, not to the stated m (lesson K1)")
    func laneMinimumCeiling() {
        // M = 8 KiB with the largest P would otherwise allocate 8 · 0xFFFFFF KiB (128 GiB) from a 8 KiB setting.
        let required = 8 * UInt64(0x00FF_FFFF) * 1024
        #expect(throws: Argon2Error.memoryAboveCeiling(
            requiredBytes: required, ceilingBytes: Argon2Parameters.maximumMemoryBytes)) {
            try Self.parameters(memoryBytes: 8192, parallelism: 0x00FF_FFFF)
        }
        #expect(throws: Argon2Error.memoryAboveCeiling(requiredBytes: 32 * 1024, ceilingBytes: 16 * 1024)) {
            try Self.parameters(memoryBytes: 8192, parallelism: 4, ceiling: 16 * 1024)
        }
    }

    @Test("Version 0x11, which KeePass reads but no known writer emits, stays refused (KDBX-NOTES G16)")
    func refusesVersion0x11() {
        #expect(throws: Argon2Error.unsupportedVersion(0x11)) { try Self.parameters(version: 0x11) }
    }

    @Test("The core refuses fewer than 8 KiB, the KDBX minimum and RFC 9106's for p = 1")
    func coreRefusesTinyMemory() {
        #expect(throws: Argon2Error.memoryOutOfRange(7 * 1024)) {
            try Argon2.hash(
                password: [], salt: [UInt8](repeating: 0, count: 8), secret: [], associatedData: [], iterations: 1,
                memoryKiB: 7, parallelism: 1, tagLength: 32, version: .v13, type: .argon2d)
        }
    }

    @Test("Refuses memory above the caller's ceiling before allocating (lesson K1)")
    func refusesAboveCeiling() throws {
        let ceiling: UInt64 = 32 << 20
        #expect(throws: Argon2Error.memoryAboveCeiling(requiredBytes: 64 << 20, ceilingBytes: ceiling)) {
            try Self.parameters(memoryBytes: 64 << 20, ceiling: ceiling)
        }
        #expect(try Self.parameters(memoryBytes: 32 << 20, ceiling: ceiling).requiredMemoryBytes == ceiling)
    }

    @Test("The core refuses a tag shorter than 4 bytes (RFC 9106 §3.1)")
    func coreRefusesShortTag() {
        #expect(throws: Argon2Error.tagLengthOutOfRange(3)) {
            try Argon2.hash(
                password: [], salt: [UInt8](repeating: 0, count: 8), secret: [], associatedData: [], iterations: 1,
                memoryKiB: 8, parallelism: 1, tagLength: 3, version: .v13, type: .argon2d)
        }
    }

    // MARK: - Cancellation (review round 1 on PR #58)

    /// Counts the cancellation checks and answers "cancel" from the `cancelAt`-th one on (1-based).
    private final class CancelProbe: @unchecked Sendable {
        private let lock = NSLock()
        private var calls = 0
        private let cancelAt: Int
        init(cancelAt: Int) { self.cancelAt = cancelAt }
        var checks: Int { lock.withLock { calls } }
        func shouldCancel() -> Bool {
            lock.withLock {
                calls += 1
                return calls >= cancelAt
            }
        }
    }

    @Test("A cancel request before the first slice or after it aborts with .cancelled", arguments: [1, 2, 5])
    func cancellationAborts(cancelAt: Int) throws {
        let parameters = try Self.parameters(iterations: 2, memoryBytes: 64 * 1024, parallelism: 2)
        let probe = CancelProbe(cancelAt: cancelAt)
        #expect(throws: Argon2Error.cancelled) {
            try parameters.deriveKey(from: [UInt8](repeating: 1, count: 32), shouldCancel: probe.shouldCancel)
        }
        // Checked once per slice, before it starts: the abort comes at the requested check, no later.
        #expect(probe.checks == cancelAt)
    }

    @Test("A cancel check that never fires checks every slice and changes nothing")
    func cancellationNeverFiring() throws {
        let vector = try #require(Self.cliVectors.first { $0.tagLength == 32 && $0.iterations == 2 })
        let parameters = try Argon2Parameters(
            variant: vector.type == .argon2d ? .argon2d : .argon2id, version: vector.version.rawValue,
            salt: vector.salt, iterations: UInt64(vector.iterations), memoryBytes: UInt64(vector.memoryKiB) * 1024,
            parallelism: vector.parallelism)
        let probe = CancelProbe(cancelAt: .max)
        #expect(try parameters.deriveKey(from: vector.password, shouldCancel: probe.shouldCancel) == vector.tag)
        #expect(probe.checks == 2 * 4) // passes × slices
    }

    // MARK: - Benchmark (docs/PERFORMANCE.md, LOT-005); run in release with KADBIX_BENCHMARK=1

    @Test(
        "Benchmark: Argon2id 64 MiB, 2 iterations, parallelism 2",
        .enabled(if: ProcessInfo.processInfo.environment["KADBIX_BENCHMARK"] == "1"))
    func benchmarkArgon2id() throws {
        let parameters = try Argon2Parameters(
            variant: .argon2id, version: 0x13, salt: [UInt8](repeating: 0x5A, count: 32), iterations: 2,
            memoryBytes: 64 << 20, parallelism: 2)
        let key = [UInt8](repeating: 0xA5, count: 32)
        var best = Duration.seconds(3600)
        for _ in 0..<5 {
            let elapsed = try ContinuousClock().measure { _ = try parameters.deriveKey(from: key) }
            best = min(best, elapsed)
        }
        print("Argon2id 64 MiB t=2 p=2: best of 5 = \(best)")
    }
}
