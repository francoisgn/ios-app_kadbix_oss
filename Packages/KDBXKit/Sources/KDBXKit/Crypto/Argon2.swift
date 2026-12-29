// SPDX-License-Identifier: MPL-2.0
import Foundation

/// Why Argon2 parameters were refused. Every refusal happens before any memory is allocated.
public enum Argon2Error: Error, Equatable, Sendable {
    /// `V` is neither 0x10 nor 0x13 (docs/specs/README.md §1.2).
    case unsupportedVersion(UInt32)
    /// The salt `S` is shorter than 8 or longer than 0x3FFFFFFF bytes (docs/specs/README.md §1.2).
    case saltLengthOutOfRange(Int)
    /// `I` is outside 1...0xFFFFFFFF (docs/specs/README.md §1.2, RFC 9106 §3.1).
    case iterationsOutOfRange(UInt64)
    /// `M` is outside 8192...0x7FFFFFFF bytes (docs/specs/README.md §1.2).
    case memoryOutOfRange(UInt64)
    /// `M` is not a whole number of KiB, the unit of RFC 9106 (KDBX-NOTES G13).
    case memoryNotMultipleOfKiB(UInt64)
    /// `P` is outside 1...0x00FFFFFF (docs/specs/README.md §1.2, RFC 9106 §3.1).
    case parallelismOutOfRange(UInt32)
    /// Fewer than 8 KiB per lane (RFC 9106 §3.1 requires m ≥ 8p) for a type other than Argon2d: `Argon2Parameters`
    /// refuses Argon2id, the core (`Argon2.hash`) refuses Argon2i and Argon2id. Argon2d is read as KeePass computes it;
    /// the others wait for KeePass Argon2id tags confirming the same rule (KDBX-NOTES G16, #210).
    case memoryBelowLaneMinimum(memoryKiB: UInt64, parallelism: UInt32)
    /// The memory matrix would exceed the ceiling the caller can afford (lesson K1: AutoFill memory limit).
    case memoryAboveCeiling(requiredBytes: UInt64, ceilingBytes: UInt64)
    /// The tag length is below the 4 bytes RFC 9106 §3.1 requires.
    case tagLengthOutOfRange(Int)
    /// The password, secret or associated data is longer than 2^32 - 1 bytes (RFC 9106 §3.1).
    case inputTooLong
    /// The caller asked to stop (`shouldCancel` returned true); the matrix was zeroed and freed.
    case cancelled
}

/// The Argon2 variants KDBX can name (KDF UUIDs EF636DDF… and 9E298B19…, docs/specs/README.md §1.2).
public enum Argon2Variant: Sendable, Equatable {
    case argon2d, argon2id
}

/// Argon2 version: 0x10 (v1.0) or 0x13 (v1.3), both allowed by KDBX (docs/specs/README.md §1.2).
public enum Argon2Version: UInt32, Sendable, Equatable {
    case v10 = 0x10
    case v13 = 0x13
}

/// Argon2 type y (RFC 9106 §3.1). Argon2i is not a KDBX KDF; it is kept internal because Argon2id runs it for its
/// first two slices (RFC 9106 §3.4.1.3) and RFC 9106 §5.2 gives it a vector.
enum Argon2Type: UInt32, Sendable {
    case argon2d = 0, argon2i = 1, argon2id = 2
}

/// Validated Argon2 parameters of a KDBX 4 file, ready to derive a key.
///
/// Validation follows the ranges of docs/specs/README.md §1.2 (kdbx.html) and RFC 9106 §3.1, except the lane minimum
/// m ≥ 8p for Argon2d, which KDBX does not impose and KeePass does not enforce (KDBX-NOTES G16), then checks the memory
/// the matrix needs against `memoryCeilingBytes`, so a constrained caller (AutoFill, lesson K1) refuses a file before
/// anything is allocated. The ceiling has no default (#363): a file can make `deriveKey` allocate up to 2 GiB, so every
/// caller (unlock, AutoFill LOT-031) states the memory it can actually afford (lesson K1). `maximumMemoryBytes`, the
/// largest `M` the KDBX specification allows, refuses no value KeePass may write (lesson K9).
public struct Argon2Parameters: Sendable, Equatable {
    /// Largest `M`, in bytes, the KDBX specification allows (docs/specs/README.md §1.2).
    public static let maximumMemoryBytes: UInt64 = 0x7FFF_FFFF

    public let variant: Argon2Variant
    public let version: Argon2Version
    public let salt: [UInt8]
    /// Passes t (`I`).
    public let iterations: UInt32
    /// Memory m in KiB: `M / 1024` (KDBX-NOTES G13).
    public let memoryKiB: UInt32
    /// Lanes p (`P`).
    public let parallelism: UInt32

    /// Bytes of the memory matrix: max(m', 8p) blocks of 1 KiB, m' = 4p·floor(m / 4p) (RFC 9106 §3.2 step 2;
    /// 8p below the lane minimum, KDBX-NOTES G16).
    public var requiredMemoryBytes: UInt64 {
        Argon2.blockCount(memoryKiB: memoryKiB, parallelism: parallelism) * UInt64(Argon2.blockBytes)
    }

    /// Validates the KDF parameters `V`, `S`, `I`, `M` (bytes) and `P` read from a KDBX header.
    public init(
        variant: Argon2Variant, version: UInt32, salt: [UInt8], iterations: UInt64, memoryBytes: UInt64,
        parallelism: UInt32, memoryCeilingBytes: UInt64
    ) throws(Argon2Error) {
        guard let knownVersion = Argon2Version(rawValue: version) else { throw .unsupportedVersion(version) }
        guard (8...0x3FFF_FFFF).contains(salt.count) else { throw .saltLengthOutOfRange(salt.count) }
        guard (1...UInt64(UInt32.max)).contains(iterations) else { throw .iterationsOutOfRange(iterations) }
        guard (8192...Self.maximumMemoryBytes).contains(memoryBytes) else { throw .memoryOutOfRange(memoryBytes) }
        guard memoryBytes.isMultiple(of: 1024) else { throw .memoryNotMultipleOfKiB(memoryBytes) }
        guard (1...0x00FF_FFFF).contains(parallelism) else { throw .parallelismOutOfRange(parallelism) }
        let memoryKiB = memoryBytes / 1024
        // KDBX-NOTES G16: only Argon2d below 8p has KeePass evidence.
        guard variant == .argon2d || memoryKiB >= 8 * UInt64(parallelism) else {
            throw .memoryBelowLaneMinimum(memoryKiB: memoryKiB, parallelism: parallelism)
        }
        self.variant = variant
        self.version = knownVersion
        self.salt = salt
        self.iterations = UInt32(iterations)
        self.memoryKiB = UInt32(memoryKiB)
        self.parallelism = parallelism
        guard requiredMemoryBytes <= memoryCeilingBytes else {
            throw .memoryAboveCeiling(requiredBytes: requiredMemoryBytes, ceilingBytes: memoryCeilingBytes)
        }
    }

    /// The 32-byte Argon2 tag of `password` (the composite key), with no secret and no associated data
    /// (docs/specs/README.md §1.2, kdbx_4.html). `shouldCancel` is asked before each slice of each pass (synchronous
    /// API: wrap `Task.isCancelled` in it; no default, #363); when it returns true the matrix is zeroed, freed, and `.cancelled` thrown.
    public func deriveKey(
        from password: [UInt8], shouldCancel: @Sendable () -> Bool
    ) throws(Argon2Error) -> [UInt8] {
        try Argon2.hash(
            password: password, salt: salt, secret: [], associatedData: [], iterations: iterations,
            memoryKiB: memoryKiB, parallelism: parallelism, tagLength: 32, version: version,
            type: variant == .argon2d ? .argon2d : .argon2id, shouldCancel: shouldCancel)
    }
}

/// Argon2 (RFC 9106), versions 0x13 and 0x10; Argon2d extended to m < 8p as KeePass 2.62 computes it (KDBX-NOTES G16).
///
/// The memory matrix is one contiguous buffer of 64-bit words (block j of lane i at word (i·q + j)·128), filled
/// slice by slice with the lanes of a slice in parallel (RFC 9106 §3.4: segments of one slice do not reference each
/// other). It is zeroed and freed before `hash` returns.
enum Argon2 {
    /// Block size in bytes and in 64-bit words (RFC 9106 §3.2).
    static let blockBytes = 1024
    static let blockWords = 128
    /// Number of slices SL (RFC 9106 §3.4).
    static let syncPoints = 4

    /// Blocks in the matrix: m' = 4p·floor(m / 4p) (RFC 9106 §3.2 step 2), but at least 8p (two blocks per segment).
    /// RFC 9106 §3.1 requires m ≥ 8p, so the floor changes nothing for RFC inputs; KDBX allows m < 8p (8 KiB with any
    /// p), and for those KeePass 2.62 runs a matrix of 8p blocks while H_0 keeps the stated m (KDBX-NOTES G16, black
    /// box, the "argon2" records of Tests/KDBXKitTests/Fixtures/vectors/keepass-2.62.json).
    static func blockCount(memoryKiB: UInt32, parallelism: UInt32) -> UInt64 {
        let quantum = 4 * UInt64(parallelism)
        return max(UInt64(memoryKiB) / quantum * quantum, 2 * quantum)
    }

    /// The Argon2 tag (RFC 9106 §3.2) of `password` with salt, optional secret K and associated data X.
    static func hash( // swiftlint:disable:this function_parameter_count
        password: [UInt8], salt: [UInt8], secret: [UInt8], associatedData: [UInt8], iterations: UInt32,
        memoryKiB: UInt32, parallelism: UInt32, tagLength: Int, version: Argon2Version, type: Argon2Type,
        shouldCancel: () -> Bool
    ) throws(Argon2Error) -> [UInt8] {
        // RFC 9106 §3.1 input ranges.
        let maxLength = Int(UInt32.max)
        guard [password, secret, associatedData].allSatisfy({ $0.count <= maxLength }) else { throw .inputTooLong }
        guard salt.count <= maxLength else { throw .saltLengthOutOfRange(salt.count) }
        guard iterations >= 1 else { throw .iterationsOutOfRange(UInt64(iterations)) }
        guard (1...0x00FF_FFFF).contains(parallelism) else { throw .parallelismOutOfRange(parallelism) }
        // 8 KiB: the KDBX minimum (docs/specs/README.md §1.2) and RFC 9106's for p = 1; below 8p, see `blockCount`.
        guard memoryKiB >= 8 else { throw .memoryOutOfRange(UInt64(memoryKiB) * 1024) }
        // Argon2i/Argon2id address blocks carry m' (RFC 9106 §3.4.1.2): no KeePass evidence below 8p (G16).
        guard type == .argon2d || UInt64(memoryKiB) >= 8 * UInt64(parallelism) else {
            throw .memoryBelowLaneMinimum(memoryKiB: UInt64(memoryKiB), parallelism: parallelism)
        }
        guard (4...maxLength).contains(tagLength) else { throw .tagLengthOutOfRange(tagLength) }

        // Step 1: H_0 (RFC 9106 §3.2, Figure 1), with the stated m even below 8p (KDBX-NOTES G16).
        let numbers = [parallelism, UInt32(tagLength), memoryKiB, iterations, version.rawValue, type.rawValue]
        let fields = [password, salt, secret, associatedData]
        var initial = [UInt8](secretCount: 4 * numbers.count + fields.reduce(0) { $0 + 4 + $1.count }) { initial in
            for value in numbers { initial.appendLittleEndian(value) }
            for field in fields {
                initial.appendLittleEndian(UInt32(field.count))
                initial += field
            }
        }
        var seed = blake2b(initial, outputLength: 64)
        PlatformCrypto.zeroizeUnshared(&initial)
        defer { PlatformCrypto.zeroizeUnshared(&seed) }

        let matrix = Matrix(
            blockCount: Int(blockCount(memoryKiB: memoryKiB, parallelism: parallelism)),
            lanes: Int(parallelism), passes: Int(iterations), version: version, type: type)
        defer { matrix.wipeAndRelease() }
        matrix.fillFirstBlocks(seed: seed)
        try matrix.fillMemory(shouldCancel: shouldCancel)
        return matrix.finalTag(length: tagLength)
    }

    /// H' (RFC 9106 §3.3, Figure 8): the variable-length hash built on BLAKE2b.
    static func variableLengthHash(_ input: [UInt8], length: Int) -> [UInt8] {
        var prefixed = [UInt8](secretCount: 4 + input.count) { prefixed in
            prefixed.appendLittleEndian(UInt32(truncatingIfNeeded: length))
            prefixed += input
        }
        defer { PlatformCrypto.zeroizeUnshared(&prefixed) }
        guard length > 64 else { return blake2b(prefixed, outputLength: length) }

        // r = ceil(T/32) - 2; V_1 = H^64(LE32(T)||A); V_k = H^64(V_{k-1}); V_{r+1} = H^(T-32r)(V_r).
        let rounds = (length + 31) / 32 - 2
        return [UInt8](secretCount: length) { output in
            // Each V_k is wiped before the next one takes its place, the last one at the end.
            var chain = blake2b(prefixed, outputLength: 64)
            output += chain[..<32]
            for round in 1...rounds {
                let next = blake2b(chain, outputLength: round < rounds ? 64 : length - 32 * rounds)
                PlatformCrypto.zeroizeUnshared(&chain)
                chain = next
                output += round < rounds ? chain[..<32] : chain[...]
            }
            PlatformCrypto.zeroizeUnshared(&chain)
        }
    }

    /// H^x (RFC 9106 §3.2): unkeyed BLAKE2b with a 1...64-byte output, which every caller here guarantees.
    private static func blake2b(_ input: [UInt8], outputLength: Int) -> [UInt8] {
        // BLAKE2b fails only on an output length outside 1...64 or an oversized key; neither can reach this point, so
        // a failure is a programming error: stop rather than derive a key from an empty digest.
        do {
            return try BLAKE2b.hash(input, outputLength: outputLength)
        } catch {
            preconditionFailure("BLAKE2b refused output length \(outputLength): \(error)")
        }
    }
}
