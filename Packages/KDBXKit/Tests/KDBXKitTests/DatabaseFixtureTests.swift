// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import KDBXKit

/// The database model of every fixture (black box): the pykeepass 4.2.0 KDBX 4.0 files, the KeePassXC 2.7.6 KDBX 4.0
/// re-save (Twofish) and the KeePassXC 2.7.6 KDBX 3.1 file. Expected content: Fixtures/vectors/xml-model.json
/// (generator beside it, from the MANIFEST files and `keepassxc-cli export`).
@Suite("Database model on fixtures")
struct DatabaseFixtureTests {
    static let vectors = TestVectors.load("xml-model")

    /// One fixture, the writer whose records apply, and how to get its decrypted payload.
    struct Fixture: Sendable, CustomTestStringConvertible {
        let name: String
        let writer: String
        let payload: @Sendable () throws -> DecryptedPayload
        var testDescription: String { name }
    }

    /// The pykeepass files and the Twofish re-save go through LOT-009's payload helper (Twofish is not wired into
    /// `KDBXFile` yet, #64); the 3.1 file through LOT-018's cached transformed key (millions of AES-KDF rounds).
    static let fixtures: [Fixture] = InnerStreamFixtureTests.fixtures.map { fixture in
        Fixture(name: fixture.file.name, writer: fixture.writer == "keepassxc" ? "keepassxc-twofish" : "pykeepass") {
            try InnerStreamFixtureTests.payload(fixture)
        }
    } + [Fixture(name: "keepassxc-2.7.6/password (KDBX 3.1)", writer: "keepassxc31") { try kdbx31Payload() }]

    static func kdbx31Payload(_ data: Data? = nil) throws -> DecryptedPayload {
        try KDBX3FileTests.open(data ?? KDBX3FileTests.password.data()).get()
    }

    static func records(_ group: String, writer: String) -> [TestVector] {
        vectors.filter { $0.string("group") == group && $0.string("writers").split(separator: ",").contains(Substring(writer)) }
    }

    /// Every entry of the tree, with the path of its group below the root ("" for the root).
    static func entries(_ group: Group, path: String = "") -> [(path: String, entry: Entry)] {
        group.entries.map { (path, $0) } + group.groups.flatMap { child in
            entries(child, path: path.isEmpty ? child.name : "\(path)/\(child.name)")
        }
    }

    static func groupPaths(_ group: Group, path: String = "") -> [String] {
        group.groups.flatMap { child in
            let childPath = path.isEmpty ? child.name : "\(path)/\(child.name)"
            return [childPath] + groupPaths(child, path: childPath)
        }
    }

    static func entry(_ database: Database, title: String) throws -> Entry {
        try #require(entries(database.root).first { $0.entry.field("Title")?.value.text == title }?.entry, "\(title)")
    }

    @Test("Vector file: provenance, 2 root names, 1 tree, 4 entry lists, 15 fields, tags, attachment, 3 histories, 6 times")
    func vectorCount() {
        #expect(Self.vectors.count == 34)
        let groups = Dictionary(grouping: Self.vectors, by: { $0.string("group") }).mapValues(\.count)
        #expect(groups == ["header": 1, "root-name": 2, "groups": 1, "entries": 4, "field": 15, "tags": 1, "attachment": 1,
                           "history": 3, "timestamp": 6])
    }

    @Test("Group tree, root name and entries per group (MANIFEST)", arguments: fixtures)
    func tree(fixture: Fixture) throws {
        let database = try Database(payload: fixture.payload(), options: .tests())
        let rootName = try #require(Self.records("root-name", writer: fixture.writer).first)
        #expect(database.root.name == rootName.string("text"))
        let tree = try #require(Self.records("groups", writer: fixture.writer).first)
        #expect(Self.groupPaths(database.root).sorted() == tree.string("paths").split(separator: ";").map(String.init))
        let entries = Self.entries(database.root)
        for record in Self.records("entries", writer: fixture.writer) {
            let titles = entries.filter { $0.path == record.string("path") }.compactMap { $0.entry.field("Title")?.value.text }
            #expect(titles.sorted().joined(separator: ";") == record.string("titles"), "\(record.string("id"))")
        }
    }

    @Test("Every field value and its protection, Unicode notes, TOTP fields byte for byte (K4)", arguments: fixtures)
    func fields(fixture: Fixture) throws {
        let database = try Database(payload: fixture.payload(), options: .tests())
        let records = Self.records("field", writer: fixture.writer)
        #expect(records.count == (fixture.writer == "keepassxc-twofish" ? 15 : 14))
        try Self.expectFields(database, records)
    }

    @Test("Tags, attachment content through the pool, history items", arguments: fixtures)
    func tagsAttachmentsHistory(fixture: Fixture) throws {
        let database = try Database(payload: fixture.payload(), options: .tests())
        #expect(Self.records("history", writer: fixture.writer).count == 2)
        try Self.expectTagsAttachmentsHistory(database, Self.vectors.filter {
            $0.string("writers").split(separator: ",").contains(Substring(fixture.writer))
        })
    }

    /// Each "field" record (title, key, text, protected): the value byte for byte and its protection flag. Shared
    /// with `ReferenceFixtureTests`, whose records have the same shape.
    static func expectFields(_ database: Database, _ records: [TestVector]) throws {
        for record in records where record.string("group") == "field" {
            let entry = try entry(database, title: record.string("title"))
            let field = try #require(entry.field(record.string("key")), "\(record.string("id"))")
            let expected = Array(record.string("text").utf8)
            switch field.value {
            case .plain(let text): #expect(Array(text.utf8) == expected, "\(record.string("id"))")
            case .protected(let secret): #expect(secret.bytes == expected, "\(record.string("id"))")
            }
            #expect(field.value.isProtected == (record.string("protected") == "true"), "\(record.string("id"))")
        }
    }

    /// The "tags" (sorted tag list), "attachment" (content through the pool) and "history" (count, oldest password)
    /// records among `records`. Shared with `ReferenceFixtureTests`.
    static func expectTagsAttachmentsHistory(_ database: Database, _ records: [TestVector]) throws {
        for record in records where record.string("group") == "tags" {
            let entry = try entry(database, title: record.string("title"))
            #expect(entry.tagList.sorted().joined(separator: ";") == record.string("tags"))
        }
        for record in records where record.string("group") == "attachment" {
            let entry = try entry(database, title: record.string("title"))
            let reference = try #require(entry.binaries.first { $0.key == record.string("key") })
            #expect(database.binary(reference)?.content == record.hex("content"))
        }
        for record in records where record.string("group") == "history" {
            let entry = try entry(database, title: record.string("title"))
            #expect(entry.history.count == record.int("count"), "\(record.string("id"))")
            #expect(entry.history.allSatisfy { $0.uuid == entry.uuid }, "XSD: a history item has its entry's UUID")
            if let oldest = entry.history.first {
                #expect(oldest.field("Password")?.value.text == record.string("password"), "\(record.string("id"))")
            }
        }
    }

    @Test("Every protected value is unmasked in document order: the model holds the inner-stream plaintexts (G10, K5)",
          arguments: InnerStreamFixtureTests.fixtures)
    func protectedOrder(fixture: InnerStreamFixtureTests.Fixture) throws {
        let database = try Database(payload: InnerStreamFixtureTests.payload(fixture), options: .tests())
        // Document order of the protected values as LOT-009 recorded it, against the model's values, history included.
        var modelled: [String: [String]] = [:]
        for (_, entry) in Self.entries(database.root) {
            for item in [entry] + entry.history {
                for field in item.fields where field.value.isProtected {
                    modelled[field.key, default: []].append(field.value.text ?? "<not UTF-8>")
                }
            }
        }
        var expected: [String: [String]] = [:]
        for vector in InnerStreamFixtureTests.group("protected-\(fixture.writer)") {
            expected[vector.string("key"), default: []].append(vector.string("text"))
        }
        #expect(modelled.mapValues { $0.sorted() } == expected.mapValues { $0.sorted() })
    }

    @Test("Times and Meta of a KDBX 4 file: Base64 Int64 seconds since 0001-01-01 (XSD TDateTime)")
    func kdbx4Times() throws {
        let fixture = try #require(Self.fixtures.first { $0.name == "kdbx40-argon2d-aes" })
        let database = try Database(payload: fixture.payload(), options: .tests())
        let vector = try #require(Self.records("timestamp", writer: "pykeepass").last)
        // pykeepass wrote this value in every Times field of the Banking group.
        let banking = try #require(database.root.groups.first)
        #expect(banking.times?.creation?.secondsSinceYearOne == Int64(vector.string("seconds")))
        #expect(banking.times?.lastAccess == banking.times?.creation)
        let entry = try Self.entry(database, title: "Sample login")
        #expect(entry.times?.expires == false)
        #expect(entry.times?.usageCount == 0)
        #expect(database.formatVersion == FormatVersion(major: 4, minor: 0))
        #expect(database.meta.generator == "KeePassXC")
        #expect(database.meta.memoryProtection?.protectPassword == true)
        #expect(database.meta.historyMaxItems == 10)
        #expect(database.meta.recycleBinUUID == zeroUUID)
        #expect(database.meta.customData.map(\.key) == ["KPXC_DECRYPTION_TIME_PREFERENCE", "_LAST_MODIFIED"])
        #expect(database.root.enableAutoType == .inherit)
        #expect(database.meta.unknown.isEmpty && database.root.unknown.isEmpty && entry.unknown.isEmpty)
    }

    @Test("The public entry point opens every pykeepass file to its model", arguments: KDBXFileTests.all)
    func publicEntryPoint(fixture: KDBXFileTests.Fixture) throws {
        let database = try KDBXDatabase.open(fixture.data(), key: fixture.key(), options: .tests())
        #expect(try Self.entry(database, title: "Sample login").field("Password")?.value.text
            == Self.records("field", writer: "pykeepass").first { $0.string("key") == "Password" }?.string("text"))
    }

    // MARK: - KDBX 3.1

    @Test("KDBX 3.1: Meta/HeaderHash matches the outer header's SHA-256; ISO times; pool from Meta/Binaries (GZip)")
    func kdbx31() throws {
        let payload = try Self.kdbx31Payload()
        let database = try Database(payload: payload, options: .tests())
        #expect(database.meta.headerHash == payload.headerHash)
        #expect(database.formatVersion == FormatVersion(major: 3, minor: 1))
        let vector = try #require(Self.records("timestamp", writer: "keepassxc31").first { $0.string("iso") == "2026-12-02T09:15:40Z" })
        #expect(database.meta.databaseNameChanged?.secondsSinceYearOne == Int64(vector.string("seconds")))
        #expect(database.binaries.count == 1)
        #expect(database.binaries.first?.protectInMemory == false)
    }

    @Test("All four KeePassXC 3.1 fixtures parse with HeaderHash present and checked; full ones hold every field",
          arguments: KDBX3FileTests.all)
    func kdbx31Fixtures(fixture: KDBX3FileTests.Fixture) throws {
        let data = try fixture.data()
        // The password and empty fixtures reuse the cached transformed key; the key-file ones run their KDF once.
        let payload = KDBX3FileTests.cached.contains { $0.name == fixture.name }
            ? try KDBX3FileTests.open(data, fixture: fixture).get()
            : try KDBXFile.decryptPayload(from: data, key: fixture.key(), options: .tests())
        let database = try Database(payload: payload, options: .tests())
        #expect(database.meta.headerHash != nil && database.meta.headerHash == payload.headerHash)
        guard fixture.fullContent else {
            #expect(Self.entries(database.root).isEmpty)
            return
        }
        for record in Self.records("field", writer: "keepassxc31") {
            let field = try Self.entry(database, title: record.string("title")).field(record.string("key"))
            #expect(field?.value.text == record.string("text"), "\(record.string("id"))")
        }
    }

    @Test("KDBX 3.1 tamper: an unkeyed header field changed (KDF rounds, field 6) is refused by HeaderHash (K8)")
    func kdbx31HeaderHashMismatch() throws {
        let data = try KDBX3FileTests.password.data()
        let legacy = try #require(try OuterHeader(bytes: data).legacy)
        // The cached transformed key ignores the rounds: only HeaderHash can see the change.
        let rounds = withUnsafeBytes(of: (legacy.transformRounds + 1).littleEndian) { Array($0) }
        let tampered = try KDBX3FileTests.replacingField(data, id: 6, with: rounds)
        let payload = try Self.kdbx31Payload(tampered)
        #expect(throws: KDBXError.headerHashMismatch) { try Database(payload: payload, options: .tests()) }
    }

    @Test("KDBX 3.1 HeaderHash mismatch is refused whatever the stored hash: one byte off in the expected hash")
    func kdbx31AnyMismatch() throws {
        let payload = try Self.kdbx31Payload()
        var hash = payload.headerHash
        hash[31] ^= 0x01
        let altered = DecryptedPayload(header: payload.header, headerHash: hash, bytes: payload.bytes)
        #expect(throws: KDBXError.headerHashMismatch) { try Database(payload: altered, options: .tests()) }
    }

    @Test("KDBX 3.1 cross-check: every field, tag, time and attachment equals KeePassXC's own export (password.expected.xml)")
    func kdbx31MatchesExport() throws {
        let database = try Database(payload: Self.kdbx31Payload(), options: .tests())
        let url = try #require(Bundle.module.url(forResource: "Fixtures/keepassxc-2.7.6/password.expected", withExtension: "xml"))
        let export = try DatabaseXMLReader.read(
            Array(try Data(contentsOf: url))[...], configuration: .init(stream: nil, readsBinaryPool: true, options: .tests()))
        #expect(database.meta.databaseName == export.meta.databaseName)
        #expect(Self.groupPaths(database.root) == Self.groupPaths(export.root))
        let fileEntries = Self.entries(database.root), exportEntries = Self.entries(export.root)
        #expect(fileEntries.count == exportEntries.count)
        for ((path, entry), (exportPath, exported)) in zip(fileEntries, exportEntries) {
            #expect(path == exportPath)
            for (item, exportedItem) in zip([entry] + entry.history, [exported] + exported.history) {
                #expect(Self.describe(item) == Self.describe(exportedItem))
            }
            #expect(entry.history.count == exported.history.count)
            #expect(entry.binaries.map { database.binary($0)?.content } == exported.binaries.map { export.binaryPool[$0.ref].content })
        }
    }

    /// The comparable content of an entry: UUID, tags, times, fields with protection.
    static func describe(_ entry: Entry) -> [String] {
        let times = entry.times.map { [$0.creation, $0.lastModification, $0.lastAccess, $0.expiry, $0.locationChanged] } ?? []
        return [entry.uuid.uuidString, entry.tags, times.map { "\($0?.secondsSinceYearOne ?? -1)" }.joined(separator: ",")]
            + entry.fields.map { "\($0.key)=\($0.value.text ?? "?") protected:\($0.value.isProtected)" }
    }
}
