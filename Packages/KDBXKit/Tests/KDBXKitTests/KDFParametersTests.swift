// SPDX-License-Identifier: MPL-2.0
import Foundation
import Synchronization
import Testing
@testable import KDBXKit

/// KDF dispatch from the KDF parameters dictionary (header field 11; docs/specs/README.md §1.2): `$UUID` selects
/// AES-KDF, Argon2d or Argon2id; AES-KDF takes `S` Byte[32] and `R` UInt64; Argon2 takes `V`, `S`, `I`, `M`, `P`.
@Suite("KDF parameters")
struct KDFParametersTests {
    private typealias Backend = PlatformCrypto
    typealias Item = VariantDictionary.Item

    static func uuidBytes(_ text: String) -> [UInt8] {
        guard let uuid = UUID(uuidString: text) else { return [] }
        return withUnsafeBytes(of: uuid.uuid) { Array($0) }
    }

    static let aesKDF = uuidBytes("C9D9F39A-628A-4460-BF74-0D08C18A4FEA")
    static let argon2d = uuidBytes("EF636DDF-8C29-444B-91F7-A9A403E30A0C")
    static let argon2id = uuidBytes("9E298B19-56DB-4773-B23D-FC3EC6F0A1E6")
    /// Synthetic 32-byte seed / salt (a formula, not key material).
    static let seed = [UInt8](0..<32).map { $0 &* 5 &+ 9 }

    static func aesItems(rounds: VariantDictionary.Value = .uint64(1000)) -> [Item] {
        [Item(key: "$UUID", value: .bytes(aesKDF)), Item(key: "S", value: .bytes(seed)), Item(key: "R", value: rounds)]
    }

    static func argon2Items(uuid: [UInt8] = argon2d, memory: UInt64 = 1 << 20) -> [Item] {
        [
            Item(key: "$UUID", value: .bytes(uuid)), Item(key: "V", value: .uint32(0x13)),
            Item(key: "S", value: .bytes(seed)), Item(key: "I", value: .uint64(2)),
            Item(key: "M", value: .uint64(memory)), Item(key: "P", value: .uint32(2))
        ]
    }

    static func parameters(_ items: [Item], ceiling: UInt64 = Argon2Parameters.maximumMemoryBytes) throws -> KDFParameters {
        try KDFParameters(dictionary: VariantDictionary(items: items), argon2MemoryCeilingBytes: ceiling)
    }

    static func error(_ items: [Item], ceiling: UInt64 = Argon2Parameters.maximumMemoryBytes) -> KDFError? {
        do {
            _ = try parameters(items, ceiling: ceiling)
            return nil
        } catch let error as KDFError {
            return error
        } catch {
            return nil
        }
    }

    // MARK: - Fixture dictionaries (pykeepass/MANIFEST.md)

    @Test("AES-KDF fixture: 1000 rounds, 32-byte seed")
    func aesFixture() throws {
        let header = try OuterHeader(bytes: OuterHeaderFixtureTests.fixture("pykeepass/kdbx40-aeskdf-aes-nocompress"))
        let parameters = try KDFParameters.tests(dictionary: #require(header.kdfParameters))
        guard case .aesKDF(let seed, let rounds) = parameters else {
            Issue.record("not AES-KDF: \(parameters)")
            return
        }
        #expect(seed.count == 32)
        #expect(rounds == 1000)
    }

    @Test("Argon2 fixtures: variant, version 0x13, 2 iterations, 1 MiB, 2 lanes", arguments: [
        ("kdbx40-argon2d-aes", Argon2Variant.argon2d), ("kdbx40-argon2id-chacha20", .argon2id)
    ])
    func argon2Fixture(name: String, variant: Argon2Variant) throws {
        let header = try OuterHeader(bytes: OuterHeaderFixtureTests.fixture("pykeepass/\(name)"))
        let parameters = try KDFParameters.tests(dictionary: #require(header.kdfParameters))
        guard case .argon2(let argon2) = parameters else {
            Issue.record("not Argon2: \(parameters)")
            return
        }
        #expect(argon2.variant == variant)
        #expect(argon2.version == .v13)
        #expect(argon2.iterations == 2)
        #expect(argon2.memoryKiB == 1024)
        #expect(argon2.parallelism == 2)
        #expect(argon2.salt.count == 32)
    }

    // MARK: - Dispatch and validation

    @Test("Argon2d and Argon2id UUIDs select the variant")
    func argon2Dispatch() throws {
        guard case .argon2(let argon2d) = try Self.parameters(Self.argon2Items(uuid: Self.argon2d)),
              case .argon2(let argon2id) = try Self.parameters(Self.argon2Items(uuid: Self.argon2id)) else {
            Issue.record("not Argon2")
            return
        }
        #expect(argon2d.variant == .argon2d)
        #expect(argon2id.variant == .argon2id)
    }

    @Test("Missing $UUID, unknown or malformed $UUID: typed errors")
    func uuidErrors() {
        #expect(Self.error(Array(Self.aesItems().dropFirst())) == .missingParameter("$UUID"))
        let unknown = [UInt8](repeating: 0xAB, count: 16)
        #expect(Self.error([Item(key: "$UUID", value: .bytes(unknown))] + Self.aesItems().dropFirst()) == .unknownKDF(unknown))
        #expect(Self.error([Item(key: "$UUID", value: .bytes([1, 2, 3]))]) == .unknownKDF([1, 2, 3]))
        #expect(Self.error([Item(key: "$UUID", value: .string("AES"))]) == .invalidParameter("$UUID"))
    }

    @Test("AES-KDF: S and R required, S exactly 32 bytes (AES-256 key), R a UInt64")
    func aesErrors() {
        #expect(Self.error(Self.aesItems().filter { $0.key != "S" }) == .missingParameter("S"))
        #expect(Self.error(Self.aesItems().filter { $0.key != "R" }) == .missingParameter("R"))
        #expect(Self.error(Self.aesItems(rounds: .uint32(1000))) == .invalidParameter("R"))
        let shortSeed = Self.aesItems().map { $0.key == "S" ? Item(key: "S", value: .bytes(Array(Self.seed.prefix(16)))) : $0 }
        #expect(Self.error(shortSeed) == .invalidParameter("S"))
    }

    @Test("AES-KDF rounds are never refused, even 2^64 - 1 (lesson K9: cost is the caller's to warn about)")
    func aesRoundsNotBounded() throws {
        guard case .aesKDF(_, let rounds) = try Self.parameters(Self.aesItems(rounds: .uint64(.max))) else {
            Issue.record("not AES-KDF")
            return
        }
        #expect(rounds == .max)
    }

    @Test("Argon2: each of V, S, I, M, P required with its type", arguments: ["V", "S", "I", "M", "P"])
    func argon2Missing(key: String) {
        let items = Self.argon2Items()
        #expect(Self.error(items.filter { $0.key != key }) == .missingParameter(key))
        let wrongType = items.map { $0.key == key ? Item(key: key, value: .string("x")) : $0 }
        #expect(Self.error(wrongType) == .invalidParameter(key))
    }

    @Test("Argon2 ranges and the caller's memory ceiling come from Argon2Parameters (lesson K1)")
    func argon2Ceiling() {
        #expect(Self.error(Self.argon2Items(memory: 1000)) == .argon2(.memoryOutOfRange(1000)))
        #expect(Self.error(Self.argon2Items(), ceiling: 512 * 1024)
            == .argon2(.memoryAboveCeiling(requiredBytes: 1 << 20, ceilingBytes: 512 * 1024)))
    }

    // MARK: - Transform

    @Test("AES-KDF transform = aesKDF(key, S, R)")
    func aesTransform() throws {
        let key = Backend.sha256(Array(utf8: "composite"))
        let transformed = try Self.parameters(Self.aesItems()).transform(key, shouldCancel: { false })
        #expect(transformed == (try Backend.aesKDF(key: key, seed: Self.seed, rounds: 1000, shouldCancel: { false })))
    }

    @Test("Argon2 transform = Argon2Parameters.deriveKey")
    func argon2Transform() throws {
        let key = Backend.sha256(Array(utf8: "composite"))
        let parameters = try Self.parameters(Self.argon2Items())
        guard case .argon2(let argon2) = parameters else {
            Issue.record("not Argon2")
            return
        }
        #expect(try parameters.transform(key, shouldCancel: { false }) == (try argon2.deriveKey(from: key, shouldCancel: { false })))
    }

    @Test("Cancellation: AES-KDF with 2^64 - 1 rounds stops when asked, Argon2 too", arguments: [true, false])
    func cancellation(aes: Bool) throws {
        let items = aes ? Self.aesItems(rounds: .uint64(.max)) : Self.argon2Items()
        let parameters = try Self.parameters(items)
        let calls = Atomic<Int>(0)
        // Let the first check pass, so the AES-KDF loop really starts before it is cancelled.
        let shouldCancel: @Sendable () -> Bool = { calls.add(1, ordering: .relaxed).newValue > 1 }
        #expect(throws: KDFError.cancelled) {
            _ = try parameters.transform(Backend.sha256([]), shouldCancel: shouldCancel)
        }
        #expect(calls.load(ordering: .relaxed) >= 2)
    }
}
