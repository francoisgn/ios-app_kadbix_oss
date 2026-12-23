// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import KDBXKit

/// The Kadbix side of the live exchange with KeePassXC and KeePass (LOT-015): `Fixtures/roundtrip/gate.sh` calls it
/// between the other app's steps. Off without `KADBIX_ROUNDTRIP_DIR` (the exchange folder).
@Suite("Round trip: live exchange", .serialized,
       .enabled(if: ProcessInfo.processInfo.environment["KADBIX_ROUNDTRIP_DIR"] != nil))
struct RoundTripExchangeTests {
    static var folder: URL {
        URL(fileURLWithPath: ProcessInfo.processInfo.environment["KADBIX_ROUNDTRIP_DIR"] ?? "/nonexistent", isDirectory: true)
    }

    static func write(_ database: Database, as name: String, key: CompositeKey) throws {
        let options = KDBXSaveOptions(upgradesKDBX3: true)
        try KDBXDatabase.save(database, key: key, options: options).write(to: folder.appendingPathComponent(name + ".kdbx"))
        // The records are the edited model's, not those of the file read back; only the version is the save's choice.
        var saved = database
        saved.formatVersion = try KDBXDatabase.outputVersion(for: database, options: options)
        try writeRecords(saved, as: name)
    }

    static func writeRecords(_ database: Database, as name: String) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
        try encoder.encode(RoundTripRecords.of(database)).write(to: folder.appendingPathComponent(name + ".records.json"))
    }

    static func files(_ prefix: String) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path)
            .filter { $0.hasPrefix(prefix) && $0.hasSuffix(".kdbx") }.map { String($0.dropLast(5)) }.sorted()
    }

    /// Step 1: `k-<seed>-<key>.kdbx`, the scenario on each KeePass 2.62 file (version × KDF × cipher) with each key type.
    @Test("write: the scenario on every version, KDF, cipher and key type")
    func write() throws {
        for seed in RoundTripCase.seeds {
            let database = try RoundTripCase.scenario(on: seed)
            for keyType in RoundTripCase.KeyType.allCases {
                try Self.write(database, as: "k-\(seed)-\(keyType.rawValue)", key: keyType.key())
            }
        }
        for name in RoundTripCase.specialNames {
            let database = try #require(try RoundTripCase.special(only: name))
            try Self.write(database, as: "k-\(name)-pw", key: RoundTripCase.KeyType.password.key())
        }
    }

    /// Step 3: opens every file the other app edited (`x-…`), writes its records, edits it and saves it as `kk-…`.
    @Test("reread: what the other app saved, edited and saved again")
    func reread() throws {
        let names = try Self.files("x-")
        #expect(!names.isEmpty)
        for name in names {
            let key = try RoundTripCase.KeyType.of(name).key()
            var database = try KDBXDatabase.open(Data(contentsOf: Self.folder.appendingPathComponent(name + ".kdbx")), key: key)
            try Self.writeRecords(database, as: name)
            try RoundTripCase.secondEdit(&database)
            try Self.write(database, as: "k" + name.replacingOccurrences(of: "x-", with: "k-"), key: key)
        }
    }
}

/// The matrix of the gate: the seeds (KeePass 2.62's files) and the key types.
enum RoundTripCase {
    static let seeds = ["kdbx40", "kdbx41"].flatMap { version in
        ["argon2d", "argon2id", "aeskdf"].flatMap { kdf in ["aes", "chacha20"].map { "\(version)-\(kdf)-\($0)" } }
    }

    enum KeyType: String, CaseIterable {
        case password = "pw", passwordAndXMLKey = "pwkeyx", xmlKey = "keyx", passwordAndRawKey = "pwraw"
        case emptyPasswordAndXMLKey = "emptykeyx"

        static let xmlKeyFile = "keepass-2.62/kdbx40-argon2d-aes-keyfile.keyx"
        static let rawKeyFile = "pykeepass/kdbx40-argon2d-chacha20-keyfile.key"

        func key() throws -> CompositeKey {
            let xml = try CompositeKeyTests.keyFile(Self.xmlKeyFile)
            return switch self {
            case .password: try CompositeKey(password: CompositeKeyTests.password(), keyFile: nil)
            case .passwordAndXMLKey: try CompositeKey(password: CompositeKeyTests.password(), keyFile: xml)
            case .xmlKey: try CompositeKey(password: nil, keyFile: xml)
            case .passwordAndRawKey:
                try CompositeKey(password: CompositeKeyTests.password(), keyFile: CompositeKeyTests.keyFile(Self.rawKeyFile))
            case .emptyPasswordAndXMLKey: try CompositeKey(password: "", keyFile: xml)
            }
        }

        static func of(_ name: String) throws -> Self {
            try #require(Self(rawValue: String(name.split(separator: "-").last ?? "")))
        }
    }

    static func open(seed: String) throws -> Database {
        try KDBXDatabase.open(
            Data(contentsOf: KeyFileTests.fixture("keepass-2.62/\(seed).kdbx")), key: KeyType.password.key())
    }

    static func scenario(on seed: String) throws -> Database {
        try RoundTripScenario.run(on: open(seed: seed), uses41: seed.hasPrefix("kdbx41"))
    }

    /// Vaults outside the matrix: almost nothing in the file (every optional element absent, #24), content no KeePass
    /// schema knows (G4), values at the limits, an attachment of several HMAC blocks, a KDBX 3.1 file upgraded.
    static let specialNames = ["minimal", "unknown", "probesecret", "edge", "large", "upgrade31"]

    /// The special vault with this name; nil for a name of the matrix.
    static func special(only name: String) throws -> Database? {
        switch name {
        case "minimal": try minimal()
        case "unknown": try unknown()
        case "probesecret": try unknownSecret()
        case "edge": try edge()
        case "large": try large()
        case "upgrade31": try upgrade()
        default: nil
        }
    }

    private static let cheapKDF = "kdbx40-aeskdf-aes"

    static func minimal() throws -> Database {
        var root = Group(name: "")
        root.uuid = UUID(uuid: (0x4B, 0, 0, 0, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, 0, 1))
        var entry = Entry(fields: [EntryField(key: "Title", value: .plain("Bare entry"))])
        entry.uuid = UUID(uuid: (0x4B, 0, 0, 0, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, 0, 2))
        root.entries = [entry]
        return Database(
            formatVersion: FormatVersion(major: 4, minor: 0), meta: Meta(), root: root, deletedObjects: [], binaries: [],
            unknown: UnknownXML(), saveSettings: try open(seed: cheapKDF).saveSettings)
    }

    static func unknown() throws -> Database {
        var database = try scenario(on: "kdbx41-aeskdf-aes")
        func mark(_ unknown: inout UnknownXML, _ name: String) {
            unknown.elements.append(UnknownXMLElement(container: "", position: 99, fragment: XMLFragment(
                name: name, attributes: [XMLAttribute(name: "Kind", value: "test")], content: [.text("kept <as is>")])))
        }
        mark(&database.meta.unknown, "FutureMeta")
        mark(&database.root.unknown, "FutureGroup")
        mark(&database.root.entries[0].unknown, "FutureEntry")
        database.saveSettings?.publicCustomData = try VariantDictionary(items: [.init(key: "Kadbix.Public", value: .string("public"))])
        database.saveSettings?.unknownOuterFields = [HeaderField(id: 77, value: [1, 2, 3])]
        database.saveSettings?.unknownInnerFields = [HeaderField(id: 88, value: [4, 5, 6])]
        return database
    }

    /// A protected element no schema knows: Kadbix keeps it masked, in document order, as KDBX-NOTES G10 reads the XSD.
    static func unknownSecret() throws -> Database {
        var database = try scenario(on: cheapKDF)
        database.root.entries[0].unknown.elements.append(UnknownXMLElement(container: "", position: 99, fragment: XMLFragment(
            name: "FutureSecret", attributes: [XMLAttribute(name: "Protected", value: "True")],
            content: [.protectedText(SecretBytes(Array("masked".utf8)))])))
        return database
    }

    static func edge() throws -> Database {
        var database = try open(seed: cheapKDF)
        var entry = Entry(fields: [
            EntryField(key: "Title", value: .plain("Edge entry")),
            EntryField(key: "Password", value: .secret("a\u{1}b\u{1F}c")),
            EntryField(key: "Composed", value: .plain("\u{E9}")),
            EntryField(key: "Decomposed", value: .plain("e\u{301}")),
            EntryField(key: "Family", value: .plain("👨‍👩‍👧‍👦 \u{202E}rtl\u{202C} \u{FEFF}bom")),
            EntryField(key: "Long", value: .secret(String(repeating: "0123456789é", count: 1_000))),
            EntryField(key: "Tabs", value: .plain("\tstart\tend\t")),
            EntryField(key: "Carriage", value: .secret("one\r\ntwo\rthree")),
            EntryField(key: "Markup", value: .plain("]]> <!-- --> <?pi?> &amp; &#x41;"))
        ])
        entry.uuid = UUID(uuid: (0x4B, 0, 0, 0, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, 0, 3))
        try database.add(entry, to: database.root.uuid, now: KDBXTimestamp(secondsSinceYearOne: 63_918_000_000))
        return database
    }

    static func large() throws -> Database {
        var database = try open(seed: cheapKDF)
        var state: UInt64 = 15
        let content = (0..<2_621_440).map { _ in
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return UInt8(truncatingIfNeeded: state >> 56)
        }
        var entry = try #require(database.root.entries.first)
        entry.binaries.append(EntryBinary(key: "large.bin", ref: database.attachmentReference(content, protectInMemory: false)))
        try database.update(entry, now: KDBXTimestamp(secondsSinceYearOne: 63_918_000_000))
        return database
    }

    /// The KeePassXC 2.7.6 KDBX 3.1 file with the scenario, saved as 4.x (`format.kdbx31_save`), with a cheap KDF.
    static func upgrade() throws -> Database {
        let source = try Database(payload: KDBX3FileTests.open(KDBX3FileTests.password.data()).get())
        var database = try RoundTripScenario.run(on: source, uses41: false)
        database.saveSettings?.kdfParameters = try #require(open(seed: cheapKDF).saveSettings).kdfParameters
        return database
    }

    /// What Kadbix does to a file another app saved: a field edit and a move, everything else untouched.
    @discardableResult
    static func secondEdit(_ database: inout Database) throws -> UUID {
        let now = KDBXTimestamp(secondsSinceYearOne: 63_950_000_000)
        let titles = ["Rich entry", "Bare entry", "Edge entry", "Sample login"]
        var target: Entry?
        Database.forEachGroup(database.root) { group in
            target = target ?? group.entries.first { titles.contains($0.field("Title")?.value.text ?? "") }
        }
        let uuid = try #require(target).uuid
        var draft = try #require(EntryDraft(editing: uuid, in: database))
        draft.password.text = "third password"
        try draft.apply(to: &database, now: now)
        try database.move(.entry(uuid), to: database.root.uuid, now: now)
        return uuid
    }
}
