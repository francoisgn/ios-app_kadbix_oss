// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import KDBXKit

/// Files written by real KeePass apps (LOT-011, black box, ADR 0002 §1), one folder and one vectors file per writer:
/// - KeePassXC 2.7.10 (Fixtures/keepassxc-2.7.10/MANIFEST.md): KDBX 4.0 and 4.1 × {Argon2d, Argon2id, AES-KDF} ×
///   {AES-256, ChaCha20, Twofish}, an XML v2 key file, a 2.5 MiB attachment; expected values from keepassxc-cli.
/// - KeePass 2.62 (Fixtures/keepass-2.62/MANIFEST.md): KDBX 4.0 and 4.1 × {Argon2d, Argon2id, AES-KDF} ×
///   {AES-256, ChaCha20}, an XML v2 key file, a 3 MiB attachment, Argon2 boundaries (8 KiB, 8·p KiB, version 0x10),
///   KeePassLib's defaults; expected values from KeePass re-opening each file and its own XML export, plus the
///   content records every one of its files holds.
/// Header facts also come from each generator's own walk of the bytes, never from KDBXKit.
@Suite("Reference files written by KeePassXC 2.7.10 and KeePass 2.62 (LOT-011)", .timeLimit(.minutes(5)))
struct ReferenceFixtureTests {
    /// One file of one writer's set: its "file" record, and the set's content records (KeePass 2.62 only).
    struct File: Sendable, CustomTestStringConvertible {
        let writer: String
        let vector: TestVector
        let content: [TestVector]
        var testDescription: String { "\(writer)/\(vector.string("id"))" }
        func string(_ key: String) -> String { vector.string(key) }
    }

    static let writers = ["keepassxc-2.7.10", "keepass-2.62"]
    static let vectors = Dictionary(uniqueKeysWithValues: writers.map { ($0, TestVectors.load($0)) })
    static let files: [File] = writers.flatMap { writer in
        let all = vectors[writer] ?? []
        let content = all.filter { !["file", "argon2"].contains($0.string("group")) }
        return all.filter { $0.string("group") == "file" }.map { File(writer: writer, vector: $0, content: content) }
    }

    static func data(_ file: File, _ name: String) throws -> Data {
        let url = try #require(Bundle.module.url(forResource: "Fixtures/\(file.writer)/\(name)", withExtension: nil))
        return try Data(contentsOf: url)
    }

    static func key(_ file: File) throws -> CompositeKey {
        let keyFile = file.string("keyFile").isEmpty ? nil : try KeyFile(bytes: [UInt8](data(file, file.string("keyFile"))))
        return try CompositeKey(password: CompositeKeyTests.password(), keyFile: keyFile)
    }

    /// Argon2 with fewer than 8 KiB per lane: KeePass 2.62 writes and re-opens such a file, KDBXKit refuses it
    /// (RFC 9106 §3.1, KDBX-NOTES G16). #57 decided to accept it as KeePass does (LOT-005b); until then the refusal
    /// is what is checked here, so this test changes with that lot.
    static func belowLaneMinimum(_ file: File) -> Bool {
        file.string("kdf").hasPrefix("argon2") && file.vector.int("memoryKiB") < 8 * file.vector.int("parallelism")
    }

    /// Opens the file. Twofish is not wired into `KDBXFile` yet (#64): a known issue until it is, which turns into a
    /// failure (issue no longer recorded) the day #64 lands, so this test is then updated. Below the Argon2 lane
    /// minimum: the typed refusal of G16 (#57), and nil.
    static func open(_ file: File) throws -> Database? {
        let data = try data(file, file.string("file"))
        let key = try key(file)
        if belowLaneMinimum(file) {
            let memoryKiB = UInt64(file.vector.int("memoryKiB")), parallelism = UInt32(file.vector.int("parallelism"))
            #expect(throws: KDBXError.kdf(.argon2(.memoryBelowLaneMinimum(memoryKiB: memoryKiB, parallelism: parallelism)))) {
                try KDBXDatabase.open(data, key: key)
            }
            return nil
        }
        guard file.string("cipher") == "twofish" else { return try KDBXDatabase.open(data, key: key) }
        try withKnownIssue("Twofish is not wired into KDBXFile yet (#64)") {
            _ = try KDBXDatabase.open(data, key: key)
        } matching: { issue in
            // Only the expected refusal is known: any other error on a Twofish file is a real failure.
            guard case .unknownCipher? = issue.error as? KDBXError else { return false }
            return true
        }
        return nil
    }

    @Test("Vector files: KeePassXC 20 files, KeePass 2.62 19 files and 19 content records")
    func vectorCount() {
        let keePassXC = Self.files.filter { $0.writer == "keepassxc-2.7.10" }
        #expect(keePassXC.count == 20)
        let xcVersions = Dictionary(grouping: keePassXC, by: { $0.string("version") }).mapValues(\.count)
        #expect(xcVersions == ["4.0": 11, "4.1": 9])
        #expect(Set(keePassXC.map { "\($0.string("version"))/\($0.string("kdf"))/\($0.string("cipher"))" }).count == 18)

        let keePass = Self.files.filter { $0.writer == "keepass-2.62" }
        #expect(keePass.count == 19)
        // G8: KeePass 2.62 writes 4.1 only with a 4.1 feature, never 3.1 (not even AES-KDF + AES, no 4.x feature).
        let versions = Dictionary(grouping: keePass, by: { $0.string("version") }).mapValues(\.count)
        #expect(versions == ["4.0": 13, "4.1": 6])
        #expect(keePass.filter { $0.string("version") == "4.1" }.allSatisfy { !$0.string("groupTags").isEmpty })
        #expect(Set(keePass.map { "\($0.string("version"))/\($0.string("kdf"))/\($0.string("cipher"))" }).count == 12)
        let content = Dictionary(grouping: keePass.first?.content ?? [], by: { $0.string("group") }).mapValues(\.count)
        #expect(content == ["field": 14, "history": 3, "tags": 1, "attachment": 1])
        // KeePass's Argon2 tags below the lane minimum, kept as data for LOT-005b (#57); not used here yet.
        #expect(Self.vectors["keepass-2.62"]?.filter { $0.string("group") == "argon2" }.count == 4)
        #expect(keePass.filter(Self.belowLaneMinimum).count == 1)
        #expect(keePass.filter { $0.string("argon2Version") == "0x10" }.count == 1)
        // #66: every AES-KDF file decrypted by manifest.py names the inner stream; KeePass writes ChaCha20 (3).
        let innerStreams = keePass.map { $0.string("innerStreamID") }.filter { !$0.isEmpty }
        #expect(innerStreams == Array(repeating: "3", count: 5))

        // The selective tests below must have something to select (a vector without these fields would be skipped).
        #expect(Self.files.filter { !$0.string("attachmentName").isEmpty }.count == 2)
        #expect(Self.files.filter { !$0.string("keyFile").isEmpty }.count == 2)
        #expect(Self.files.allSatisfy { !$0.string("cipher").isEmpty && !$0.string("kdf").isEmpty })
        // G17: neither writer puts a byte after the final block; the attachments span several HMAC blocks.
        #expect(Self.files.allSatisfy { $0.string("trailingBytes") == "0" })
        #expect(Self.files.filter { !$0.string("attachmentName").isEmpty }.allSatisfy { $0.vector.int("dataBlocks") >= 3 })
    }

    @Test("File bytes match the MANIFEST (SHA-256)", arguments: files)
    func sha256(file: File) throws {
        let bytes = try [UInt8](Self.data(file, file.string("file")))
        #expect(PlatformCrypto.sha256(bytes) == file.vector.hex("sha256"))
    }

    @Test("Outer header: version, cipher, compression, KDF and its cost (writer's report, byte walk)", arguments: files)
    func header(file: File) throws {
        let header = try OuterHeader(bytes: [UInt8](Self.data(file, file.string("file"))))
        #expect(header.version.description == file.string("version"))
        let cipher = header.cipherID.uuidString.replacingOccurrences(of: "-", with: "")
        #expect(cipher == file.string("cipherUUID"))
        // The cipher the writer names is the one in the header: spec UUIDs for AES-256 and ChaCha20
        // (docs/specs/README.md §1.2); Twofish has none published (G14): neither of them.
        switch file.string("cipher") {
        case "aes256": #expect(header.cipherID == KDBXFile.aes256)
        case "chacha20": #expect(header.cipherID == KDBXFile.chaCha20)
        case "twofish": #expect(![KDBXFile.aes256, KDBXFile.chaCha20].contains(header.cipherID))
        default: Issue.record("unknown cipher name \(file.string("cipher"))")
        }
        #expect(String(header.compression.rawValue) == file.string("compression"))
        let dictionary = try #require(header.kdfParameters)
        if Self.belowLaneMinimum(file) {
            #expect(throws: KDFError.self) { try KDFParameters(dictionary: dictionary) }
            return
        }
        switch try KDFParameters(dictionary: dictionary) {
        case .aesKDF(_, let rounds):
            #expect(file.string("kdf") == "aeskdf")
            #expect(String(rounds) == file.string("rounds"))
        case .argon2(let parameters):
            #expect(file.string("kdf") == (parameters.variant == .argon2d ? "argon2d" : "argon2id"))
            #expect(String(parameters.iterations) == file.string("iterations"))
            #expect(String(parameters.memoryKiB) == file.string("memoryKiB"))
            // Recorded for KeePass 2.62 only (keepassxc-cli db-info shows neither).
            if !file.string("parallelism").isEmpty {
                #expect(String(parameters.parallelism) == file.string("parallelism"))
                #expect(String(format: "0x%02x", parameters.version.rawValue) == file.string("argon2Version"))
            }
        }
    }

    @Test("Opens to the group tree, titles, 4.1 features and (KeePass 2.62) every field, tag, attachment, history item",
          arguments: files)
    func content(file: File) throws {
        guard let database = try Self.open(file) else { return }
        #expect(database.formatVersion.description == file.string("version"))
        #expect(database.root.name == file.string("root"))
        #expect(DatabaseFixtureTests.groupPaths(database.root).sorted().joined(separator: ";") == file.string("groups"))
        let entries = DatabaseFixtureTests.entries(database.root)
        let expectedPaths = file.vector.fields.keys.filter { $0.hasPrefix("entries:") }
        #expect(!expectedPaths.isEmpty)
        for key in expectedPaths {
            let path = String(key.dropFirst("entries:".count))
            let titles = entries.filter { $0.path == path }.compactMap { $0.entry.field("Title")?.value.text }
            #expect(titles.sorted().joined(separator: ";") == file.string(key), "\(path)")
        }

        // KDBX 4.1 features: group tags, QualityCheck off, named custom icon on a group.
        let groups = [("", database.root)] + Self.groups(database.root)
        let tags = groups.filter { !$0.1.tags.isEmpty }.map { "\($0.0)=\($0.1.tags)" }.sorted()
        #expect(tags.joined(separator: ";") == file.string("groupTags"))
        let qualityOff = entries.filter { $0.entry.qualityCheck == false }.compactMap { $0.entry.field("Title")?.value.text }
        #expect(qualityOff.sorted().joined(separator: ";") == file.string("qualityCheckOff"))
        #expect(database.meta.customIcons.map { $0.name ?? "" }.joined(separator: ";") == file.string("iconNames"))
        let iconGroups = groups.filter { $0.1.customIconUUID != nil }.map(\.0).sorted()
        #expect(iconGroups.joined(separator: ";") == file.string("iconGroups"))
        let iconIDs = Set(database.meta.customIcons.map(\.uuid))
        #expect(groups.compactMap(\.1.customIconUUID).allSatisfy(iconIDs.contains))

        // The content records (KeePass 2.62's export, the same in every file and equal to the pykeepass set's).
        try DatabaseFixtureTests.expectFields(database, file.content)
        try DatabaseFixtureTests.expectTagsAttachmentsHistory(database, file.content)
    }

    @Test("A multi-MiB attachment reads back byte for byte (several HMAC blocks)",
          arguments: files.filter { !$0.string("attachmentName").isEmpty })
    func attachment(file: File) throws {
        let database = try #require(try Self.open(file))
        let entry = try DatabaseFixtureTests.entry(database, title: file.string("attachmentEntry"))
        let reference = try #require(entry.binaries.first { $0.key == file.string("attachmentName") })
        let content = try #require(database.binary(reference)).content
        #expect(content.count == file.vector.int("attachmentBytes"))
        #expect(PlatformCrypto.sha256(content) == file.vector.hex("attachmentSHA256"))
    }

    @Test("Inner random stream ID: the one manifest.py decrypted independently (#66, KDBX-NOTES G19)",
          arguments: files.filter { !$0.string("innerStreamID").isEmpty })
    func innerStream(file: File) throws {
        let payload = try KDBXFile.decryptPayload(from: Self.data(file, file.string("file")), key: Self.key(file))
        let inner = try InnerHeader(bytes: payload.bytes)
        #expect(String(inner.streamAlgorithm.rawValue) == file.string("innerStreamID"))
    }

    /// Every group below `group` with its path ("Banking/Nested").
    static func groups(_ group: Group, path: String = "") -> [(String, Group)] {
        group.groups.flatMap { child in
            let childPath = path.isEmpty ? child.name : "\(path)/\(child.name)"
            return [(childPath, child)] + groups(child, path: childPath)
        }
    }
}
