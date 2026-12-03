// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import KDBXKit

/// The files written by KeePassXC 2.7.10 (LOT-011, black box, Fixtures/keepassxc-2.7.10/MANIFEST.md): KDBX 4.0 and 4.1
/// × {Argon2d, Argon2id, AES-KDF} × {AES-256, ChaCha20, Twofish}, an XML v2 key file, a 2.5 MiB attachment. Every
/// expected value comes from keepassxc-cli (`db-info`: cipher, KDF; `export`: tree, titles, 4.1 features) or from
/// manifest.py's own walk of the bytes (version, header fields 2 and 3, SHA-256), never from KDBXKit
/// (Fixtures/vectors/keepassxc-2.7.10.json, generate.sh).
@Suite("KeePassXC 2.7.10 fixtures (LOT-011)", .timeLimit(.minutes(5)))
struct KeePassXCFixtureTests {
    static let vectors = TestVectors.load("keepassxc-2.7.10")

    static func data(_ name: String) throws -> Data {
        let url = try #require(Bundle.module.url(forResource: "Fixtures/keepassxc-2.7.10/\(name)", withExtension: nil))
        return try Data(contentsOf: url)
    }

    static func key(_ vector: TestVector) throws -> CompositeKey {
        let keyFile = vector.string("keyFile").isEmpty ? nil : try KeyFile(bytes: [UInt8](data(vector.string("keyFile"))))
        return try CompositeKey(password: CompositeKeyTests.password(), keyFile: keyFile)
    }

    /// Opens the file; Twofish is not wired into `KDBXFile` yet (#64): a known issue until it is, which turns into a
    /// failure (issue no longer recorded) the day #64 lands, so this test is then updated.
    static func open(_ vector: TestVector) throws -> Database? {
        let data = try data(vector.string("file"))
        let key = try key(vector)
        guard vector.string("cipher") == "twofish" else { return try KDBXDatabase.open(data, key: key) }
        try withKnownIssue("Twofish is not wired into KDBXFile yet (#64)") {
            _ = try KDBXDatabase.open(data, key: key)
        } matching: { issue in
            // Only the expected refusal is known: any other error on a Twofish file is a real failure.
            guard case .unknownCipher? = issue.error as? KDBXError else { return false }
            return true
        }
        return nil
    }

    @Test("Vector file: 18 cipher × KDF × version files, a key file one, an attachment one")
    func vectorCount() {
        #expect(Self.vectors.count == 20)
        let versions = Dictionary(grouping: Self.vectors, by: { $0.string("version") }).mapValues(\.count)
        #expect(versions == ["4.0": 11, "4.1": 9])
        let combinations = Set(Self.vectors.map { "\($0.string("version"))/\($0.string("kdf"))/\($0.string("cipher"))" })
        #expect(combinations.count == 18)
        // The selective tests below must have something to select (a vector without these fields would be skipped).
        #expect(Self.vectors.filter { !$0.string("attachmentName").isEmpty }.count == 1)
        #expect(Self.vectors.filter { !$0.string("keyFile").isEmpty }.count == 1)
        #expect(Self.vectors.allSatisfy { !$0.string("cipher").isEmpty && !$0.string("kdf").isEmpty })
        // G17: KeePassXC writes nothing after the final block; the attachment spans several HMAC blocks.
        #expect(Self.vectors.allSatisfy { $0.string("trailingBytes") == "0" })
        #expect(Self.vectors.filter { !$0.string("attachmentName").isEmpty }.allSatisfy { $0.int("dataBlocks") >= 3 })
    }

    @Test("File bytes match the MANIFEST (SHA-256)", arguments: vectors)
    func sha256(vector: TestVector) throws {
        let bytes = try [UInt8](Self.data(vector.string("file")))
        #expect(PlatformCrypto.sha256(bytes) == vector.hex("sha256"))
    }

    @Test("Outer header: version, cipher, compression, KDF and its cost (keepassxc-cli db-info, byte walk)", arguments: vectors)
    func header(vector: TestVector) throws {
        let header = try OuterHeader(bytes: [UInt8](Self.data(vector.string("file"))))
        #expect(header.version.description == vector.string("version"))
        let cipher = header.cipherID.uuidString.replacingOccurrences(of: "-", with: "")
        #expect(cipher == vector.string("cipherUUID"))
        // The cipher keepassxc-cli names (db-info) is the one in the header: spec UUIDs for AES-256 and ChaCha20
        // (docs/specs/README.md §1.2); Twofish has none published (G14): neither of them.
        switch vector.string("cipher") {
        case "aes256": #expect(header.cipherID == KDBXFile.aes256)
        case "chacha20": #expect(header.cipherID == KDBXFile.chaCha20)
        case "twofish": #expect(![KDBXFile.aes256, KDBXFile.chaCha20].contains(header.cipherID))
        default: Issue.record("unknown cipher name \(vector.string("cipher"))")
        }
        #expect(String(header.compression.rawValue) == vector.string("compression"))
        let dictionary = try #require(header.kdfParameters)
        switch try KDFParameters(dictionary: dictionary) {
        case .aesKDF(_, let rounds):
            #expect(vector.string("kdf") == "aeskdf")
            #expect(String(rounds) == vector.string("rounds"))
        case .argon2(let parameters):
            #expect(vector.string("kdf") == (parameters.variant == .argon2d ? "argon2d" : "argon2id"))
            #expect(String(parameters.iterations) == vector.string("iterations"))
            #expect(String(parameters.memoryKiB) == vector.string("memoryKiB"))
        }
    }

    @Test("Opens to the group tree and the entry titles keepassxc-cli exports", arguments: vectors)
    func tree(vector: TestVector) throws {
        guard let database = try Self.open(vector) else { return }
        #expect(database.formatVersion.description == vector.string("version"))
        #expect(database.root.name == vector.string("root"))
        #expect(DatabaseFixtureTests.groupPaths(database.root).sorted().joined(separator: ";") == vector.string("groups"))
        let entries = DatabaseFixtureTests.entries(database.root)
        let expectedPaths = vector.fields.keys.filter { $0.hasPrefix("entries:") }
        #expect(!expectedPaths.isEmpty)
        for key in expectedPaths {
            let path = String(key.dropFirst("entries:".count))
            let titles = entries.filter { $0.path == path }.compactMap { $0.entry.field("Title")?.value.text }
            #expect(titles.sorted().joined(separator: ";") == vector.string(key), "\(path)")
        }
    }

    @Test("KDBX 4.1 features: group tags, QualityCheck off, named custom icon on a group", arguments: vectors)
    func features41(vector: TestVector) throws {
        guard let database = try Self.open(vector) else { return }
        let groups = [("", database.root)] + Self.groups(database.root)
        let tags = groups.filter { !$0.1.tags.isEmpty }.map { "\($0.0)=\($0.1.tags)" }.sorted()
        #expect(tags.joined(separator: ";") == vector.string("groupTags"))
        let qualityOff = DatabaseFixtureTests.entries(database.root).filter { $0.entry.qualityCheck == false }
            .compactMap { $0.entry.field("Title")?.value.text }.sorted()
        #expect(qualityOff.joined(separator: ";") == vector.string("qualityCheckOff"))
        #expect(database.meta.customIcons.map { $0.name ?? "" }.joined(separator: ";") == vector.string("iconNames"))
        let iconGroups = groups.filter { $0.1.customIconUUID != nil }.map(\.0).sorted()
        #expect(iconGroups.joined(separator: ";") == vector.string("iconGroups"))
        let iconIDs = Set(database.meta.customIcons.map(\.uuid))
        #expect(groups.compactMap(\.1.customIconUUID).allSatisfy(iconIDs.contains))
    }

    @Test("A 2.5 MiB attachment imported by KeePassXC reads back byte for byte (several HMAC blocks)",
          arguments: vectors.filter { !$0.string("attachmentName").isEmpty })
    func attachment(vector: TestVector) throws {
        let database = try #require(try Self.open(vector))
        let entry = try DatabaseFixtureTests.entry(database, title: vector.string("attachmentEntry"))
        let reference = try #require(entry.binaries.first { $0.key == vector.string("attachmentName") })
        let content = try #require(database.binary(reference)).content
        #expect(content.count == vector.int("attachmentBytes"))
        #expect(PlatformCrypto.sha256(content) == vector.hex("attachmentSHA256"))
    }

    /// Every group below `group` with its path ("Banking/Nested").
    static func groups(_ group: Group, path: String = "") -> [(String, Group)] {
        group.groups.flatMap { child in
            let childPath = path.isEmpty ? child.name : "\(path)/\(child.name)"
            return [(childPath, child)] + groups(child, path: childPath)
        }
    }
}
