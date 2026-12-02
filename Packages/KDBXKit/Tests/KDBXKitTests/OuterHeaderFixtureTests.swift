// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import KDBXKit

/// Outer headers of files written by reference applications (black box, ADR 0002):
/// Fixtures/keepassxc-2.7.6/MANIFEST.md (KDBX 3.1) and Fixtures/pykeepass/MANIFEST.md (KDBX 4.0).
@Suite("Outer header of fixture files")
struct OuterHeaderFixtureTests {
    static func fixture(_ path: String) throws -> Data {
        let url = try #require(Bundle.module.url(forResource: "Fixtures/\(path)", withExtension: "kdbx"))
        return try Data(contentsOf: url)
    }

    static let aes256 = UUID(uuidString: "31C1F2E6-BF71-4350-BE58-05216AFC5AFF")
    static let chaCha20 = UUID(uuidString: "D6038A2B-8B6F-4CB5-A524-339A31DBB59A")

    @Test("KeePassXC 3.1 password.kdbx: AES-256, GZip, 32-byte seed, 16-byte IV, 4838709 rounds (MANIFEST.md)")
    func keePassXC31() throws {
        let header = try OuterHeader(bytes: Self.fixture("keepassxc-2.7.6/password"))
        #expect(header.version == FormatVersion(major: 3, minor: 1))
        #expect(header.cipherID == Self.aes256)
        #expect(header.compression == .gzip)
        #expect(header.masterSeed.count == 32)
        #expect(header.encryptionIV.count == 16)
        let legacy = try #require(header.legacy)
        #expect(legacy.transformRounds == 4_838_709)
        #expect(legacy.transformSeed.count == 32)
        #expect(legacy.protectedStreamKey.count == 32)
        #expect(legacy.streamStartBytes.count == 32)
        #expect(header.fields.last?.id == 0)
        #expect(header.unknownFields.isEmpty)
    }

    @Test("KeePassXC 3.1 fixtures: transform rounds of MANIFEST.md", arguments: [
        ("password-and-keyfile", UInt64(4_109_589)), ("keyfile-only", 5_263_158), ("empty", 5_882_353)
    ])
    func keePassXCRounds(name: String, rounds: UInt64) throws {
        let header = try OuterHeader(bytes: Self.fixture("keepassxc-2.7.6/\(name)"))
        #expect(header.legacy?.transformRounds == rounds)
    }

    /// One pykeepass file and what its MANIFEST.md says about it.
    struct Kdbx4Case: Sendable, CustomTestStringConvertible {
        let name: String
        let cipher: UUID?
        let kdf: String
        let compression: OuterHeader.CompressionAlgorithm
        var testDescription: String { name }
    }

    @Test("pykeepass 4.0 files: cipher and KDF UUID of MANIFEST.md, KDF parameters round-trip byte-exact", arguments: [
        Kdbx4Case(name: "kdbx40-argon2d-aes", cipher: aes256, kdf: "EF636DDF-8C29-444B-91F7-A9A403E30A0C", compression: .gzip),
        Kdbx4Case(name: "kdbx40-argon2id-chacha20", cipher: chaCha20, kdf: "9E298B19-56DB-4773-B23D-FC3EC6F0A1E6", compression: .gzip),
        Kdbx4Case(name: "kdbx40-aeskdf-aes-nocompress", cipher: aes256, kdf: "C9D9F39A-628A-4460-BF74-0D08C18A4FEA", compression: .none),
        Kdbx4Case(
            name: "kdbx40-argon2d-chacha20-keyfile", cipher: chaCha20, kdf: "EF636DDF-8C29-444B-91F7-A9A403E30A0C", compression: .gzip)
    ])
    func pykeepass40(file: Kdbx4Case) throws {
        let (name, cipher, kdf, compression) = (file.name, file.cipher, file.kdf, file.compression)
        let bytes = try Self.fixture("pykeepass/\(name)")
        let header = try OuterHeader(bytes: bytes)
        #expect(header.version == FormatVersion(major: 4, minor: 0))
        #expect(header.cipherID == cipher)
        #expect(header.compression == compression)
        #expect(header.encryptionIV.count == (cipher == Self.chaCha20 ? 12 : 16))
        let parameters = try #require(header.kdfParameters)
        let kdfID = try #require(UUID(uuidString: kdf))
        #expect(parameters["$UUID"] == .bytes(withUnsafeBytes(of: kdfID.uuid) { Array($0) }))
        let raw = try #require(header.fields.first { $0.id == 11 }?.value)
        #expect(parameters.serialized() == raw)
    }
}
