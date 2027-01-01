// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import KDBXKit

/// The Kadbix side of the live exchange with KeePassXC and KeePass (LOT-015): `Fixtures/roundtrip/gate.py` calls it
/// between the other app's steps. Off without `KADBIX_ROUNDTRIP_DIR` (the exchange folder).
@Suite("Round trip: live exchange", .serialized,
       .enabled(if: ProcessInfo.processInfo.environment["KADBIX_ROUNDTRIP_DIR"] != nil))
struct RoundTripExchangeTests {
    static var folder: URL {
        URL(fileURLWithPath: ProcessInfo.processInfo.environment["KADBIX_ROUNDTRIP_DIR"] ?? "/nonexistent", isDirectory: true)
    }

    static func write(_ database: Database, as name: String, key: CompositeKey) throws {
        let options = KDBXSaveOptions.tests(upgradesKDBX3: true)
        let data = try KDBXDatabase.save(database, key: key, options: options)
        try data.write(to: folder.appendingPathComponent(name + ".kdbx"))
        // The records are the edited model's, not those of the file read back; only the version is the save's choice.
        var saved = database
        saved.formatVersion = try KDBXDatabase.outputVersion(for: database, upgradesKDBX3: options.upgradesKDBX3)
        try writeRecords(saved, as: name)
        // What no export of the other app says (flags, unreferenced contents, header fields) is held here.
        let reread = RoundTripRecords.of(try KDBXDatabase.open(data, key: key, options: .tests()))
        let lost = RoundTripFixtureTests.differences(reread, RoundTripRecords.of(saved))
        #expect(lost == [], "\(name)")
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
            for keyType in RoundTripCase.KeyType.matrix {
                try Self.write(database, as: "k-\(seed)-\(keyType.rawValue)", key: keyType.key())
            }
        }
        for name in RoundTripCase.specialNames {
            let database = try #require(try RoundTripCase.special(only: name))
            try Self.write(database, as: "k-\(name)", key: RoundTripCase.KeyType.of(name).key())
        }
        // As Kadbix creates it (LOT-043), with no entry: the other app only reads it, its edit needs an entry.
        for keyType in [RoundTripCase.KeyType.password, .passwordAndXMLKey] {
            try Self.write(RoundTripCase.created(), as: "n-new-\(keyType.rawValue)", key: keyType.key())
        }
        // The master password left empty: the name says how the other app must open it (KDBX-NOTES G41).
        let keyFile = try CompositeKeyTests.keyFile(RoundTripCase.KeyType.xmlKeyFile)
        try Self.write(RoundTripCase.created(), as: "n-new-emptypw", key: CompositeKey(forNewVault: "", keyFile: nil))
        try Self.write(RoundTripCase.created(), as: "n-new-keyx", key: CompositeKey(forNewVault: "", keyFile: keyFile))
    }

    /// Step 4: opens every file the other app edited (`x-…`), writes its records, edits it and saves it as `kk-…`.
    @Test("reread: what the other app saved, edited and saved again")
    func reread() throws {
        let names = try Self.files("x-")
        #expect(!names.isEmpty)
        for name in names {
            let key = try RoundTripCase.KeyType.of(name).key()
            let file = try Data(contentsOf: Self.folder.appendingPathComponent(name + ".kdbx"))
            var database = try KDBXDatabase.open(file, key: key, options: .tests())
            try Self.writeRecords(database, as: name)
            try RoundTripCase.secondEdit(&database)
            try Self.write(database, as: "kk" + name.dropFirst(), key: key)
        }
    }

    /// Step 6: the records of what the other app saved of Kadbix's `kk-…` (`y-…`), history attachments included.
    @Test("lastread: what the other app saved of Kadbix's second save")
    func lastread() throws {
        let names = try Self.files("y-")
        #expect(!names.isEmpty)
        for name in names {
            let data = try Data(contentsOf: Self.folder.appendingPathComponent(name + ".kdbx"))
            try Self.writeRecords(KDBXDatabase.open(data, key: RoundTripCase.KeyType.of(name).key(), options: .tests()), as: name)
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
        case emptyPasswordAndXMLKey = "emptykeyx", nonASCIIPassword = "unipw"
        case emptyPassword = "emptypw"

        /// The others are the key of one special vault each.
        static let matrix = allCases.filter { ![.nonASCIIPassword, .emptyPassword].contains($0) }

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
            case .emptyPassword: try CompositeKey(password: "", keyFile: nil)
            case .nonASCIIPassword: try CompositeKey(password: "é 日本 " + CompositeKeyTests.password(), keyFile: nil)
            }
        }

        static func of(_ name: String) throws -> Self {
            try #require(Self(rawValue: String(name.split(separator: "-").last ?? "")))
        }
    }

    static func open(seed: String) throws -> Database {
        try KDBXDatabase.open(
            Data(contentsOf: KeyFileTests.fixture("keepass-2.62/\(seed).kdbx")), key: KeyType.password.key(), options: .tests())
    }

    static func scenario(on seed: String) throws -> Database {
        try RoundTripScenario.run(on: open(seed: seed), uses41: seed.hasPrefix("kdbx41"))
    }

    /// Vaults outside the matrix: almost nothing in the file (every optional element absent, #24), content no KeePass
    /// schema knows (G4), values at the limits, an attachment of several HMAC blocks, a KDBX 3.1 file upgraded.
    static let specialNames = [
        "minimal-pw", "unknown-pw", "probesecret-pw", "edge-pw", "large-pw", "upgrade31-pw", "settings-unipw", "keepass-pw",
        "created-pwkeyx", "created-emptypw"
    ]

    /// The special vault with this name; nil for a name of the matrix.
    static func special(only name: String) throws -> Database? {
        switch name {
        case "minimal-pw": try minimal()
        case "unknown-pw": try unknown()
        case "probesecret-pw": try unknownSecret()
        case "edge-pw": try edge()
        case "large-pw": try large()
        case "upgrade31-pw": try upgrade()
        case "settings-unipw": try settings()
        case "keepass-pw": try keepass()
        case "created-pwkeyx", "created-emptypw": try createdAndUsed()
        default: nil
        }
    }

    private static let cheapKDF = "kdbx40-aeskdf-aes"

    /// A new vault as Kadbix makes it (LOT-043), its own Argon2id parameters included.
    static func created() throws -> Database {
        try Database(newVaultNamed: "Coffre neuf & <é>", now: KDBXTimestamp(secondsSinceYearOne: 63_918_000_000))
    }

    /// The same with a first entry, made with the editor's draft.
    static func createdAndUsed() throws -> Database {
        var database = try created()
        var draft = EntryDraft(newEntryIn: database.root.uuid, of: database)
        draft.title.text = "Bare entry"
        draft.password.text = "first password"
        try draft.apply(to: &database, now: KDBXTimestamp(secondsSinceYearOne: 63_918_000_060))
        return database
    }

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
        func future(_ name: String) -> UnknownXMLElement {
            UnknownXMLElement(container: "", position: 99, fragment: XMLFragment(
                name: name, attributes: [XMLAttribute(name: "Kind", value: "test")], content: [.text("kept <as is>")]))
        }
        // Everywhere the model keeps unknown content, and an attachment content nothing refers to.
        database.meta.unknown.elements.append(future("FutureMeta"))
        database.meta.memoryProtection?.unknown.elements.append(future("FutureProtection"))
        database.meta.customData[0].unknown.elements.append(future("FutureItem"))
        database.deletedObjects[0].unknown.elements.append(future("FutureDeletion"))
        database.root.unknown.elements.append(future("FutureGroup"))
        let index = try #require(database.root.entries.firstIndex { $0.autoType?.associations.isEmpty == false && !$0.binaries.isEmpty })
        database.root.entries[index].unknown.elements.append(future("FutureEntry"))
        database.root.entries[index].fields[0].unknown.elements.append(future("FutureField"))
        database.root.entries[index].binaries[0].unknown.elements.append(future("FutureAttachment"))
        database.root.entries[index].autoType?.associations[0].unknown.elements.append(future("FutureAssociation"))
        database.binaries.append(InnerBinary(flags: 1, content: Array("nothing refers to this".utf8)))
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
            EntryField(key: "Password", value: .secret("edge")),
            EntryField(key: "Control", value: .secret("a\u{1}b\u{1F}c")),
            EntryField(key: "Key \u{E9}", value: .plain("composed key")),
            EntryField(key: "Key e\u{301}", value: .plain("decomposed key")),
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

    /// What KeePass 2.62 changes by itself (KDBX-NOTES G33, G34): unprotected values of white space only, and a 4.1 file
    /// whose only 4.1 content is a `PreviousParentGroup`, which Kadbix keeps at 4.1 (G8).
    static func keepass() throws -> Database {
        var database = try open(seed: cheapKDF)
        database.formatVersion = FormatVersion(major: 4, minor: 1)
        let now = KDBXTimestamp(secondsSinceYearOne: 63_918_000_000)
        var entry = Entry(fields: [EntryField(key: "Title", value: .plain("White space"))])
        for (key, text) in [("CR", "\r"), ("CRLF", "\r\n"), ("Mixed", " \r\n "), ("Tab", "\t"), ("LF", "\n")] {
            entry.fields.append(EntryField(key: key, value: .plain(text)))
            entry.fields.append(EntryField(key: "Protected " + key, value: .secret(text)))
        }
        entry.uuid = UUID(uuid: (0x4B, 0, 0, 0, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, 0, 6))
        var group = Group(name: "Moved to")
        group.uuid = UUID(uuid: (0x4B, 0, 0, 0, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, 0, 7))
        try database.add(entry, to: database.root.uuid, now: now)
        try database.add(group, to: database.root.uuid, now: now)
        try database.move(.entry(entry.uuid), to: group.uuid, now: now)
        return database
    }

    /// Every setting of the vault and of a group away from its default, another KDF cost, no compression, and what other
    /// apps leave in fields.
    static func settings() throws -> Database {
        var database = try open(seed: "kdbx40-argon2id-chacha20")
        let now = KDBXTimestamp(secondsSinceYearOne: 63_918_000_000)
        var group = Group(name: "Closed group")
        group.uuid = UUID(uuid: (0x4B, 0, 0, 0, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, 0, 4))
        group.isExpanded = false
        group.enableAutoType = .disabled
        group.enableSearching = .disabled
        group.defaultAutoTypeSequence = "{PASSWORD}{ENTER}"
        group.iconID = 27
        var times = Times()
        times.usageCount = 7
        group.times = times
        var entry = Entry(fields: [
            EntryField(key: "Title", value: .plain("References")),
            EntryField(key: "UserName", value: .plain("{REF:U@T:Sample login}")),
            EntryField(key: "Password", value: .secret("{REF:P@T:Sample login}")),
            EntryField(key: "KPEX_PASSKEY_USERNAME", value: .plain("zoé")),
            EntryField(key: "Several lines", value: .secret("-- BEGIN TEST --\nAAAA\nBBBB\n-- END TEST --\n"))
        ])
        entry.uuid = UUID(uuid: (0x4B, 0, 0, 0, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, 0, 5))
        entry.times = times
        group.entries = [entry]
        group.lastTopVisibleEntry = entry.uuid
        try database.add(group, to: database.root.uuid, now: now)
        database.meta.historyMaxItems = 7
        database.meta.historyMaxSize = 123_456
        database.meta.maintenanceHistoryDays = 30
        database.meta.masterKeyChangeRecommended = 90
        database.meta.masterKeyChangeForced = 180
        database.meta.masterKeyChangeForceOnce = true
        database.meta.entryTemplatesGroup = group.uuid
        database.meta.entryTemplatesGroupChanged = now
        database.meta.lastSelectedGroup = group.uuid
        database.meta.lastTopVisibleGroup = group.uuid
        database.meta.memoryProtection = MemoryProtection(
            protectTitle: true, protectUserName: true, protectPassword: false, protectURL: true, protectNotes: true)
        let cost = ["I": VariantDictionary.Value.uint64(3), "M": .uint64(2_097_152), "P": .uint32(1)]
        let items = try #require(database.saveSettings).kdfParameters.items.map { item in
            VariantDictionary.Item(key: item.key, value: cost[item.key] ?? item.value)
        }
        database.saveSettings?.kdfParameters = try VariantDictionary(items: items)
        database.saveSettings?.compression = .none
        return database
    }

    /// Two HMAC blocks (kdbx.html: 1 MiB each), and five history items still fit in the default `HistoryMaxSize`: over
    /// it, each app removes the oldest, as the vault asks.
    static func large() throws -> Database {
        var database = try open(seed: cheapKDF)
        var state: UInt64 = 15
        let content = (0..<1_200_000).map { _ in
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
        let source = try Database(payload: KDBX3FileTests.open(KDBX3FileTests.password.data()).get(), options: .tests())
        var database = try RoundTripScenario.run(on: source, uses41: false)
        database.saveSettings?.kdfParameters = try #require(open(seed: cheapKDF).saveSettings).kdfParameters
        return database
    }

    /// What Kadbix does to a file another app saved: a field edit and a move, everything else untouched.
    @discardableResult
    static func secondEdit(_ database: inout Database) throws -> UUID {
        let now = KDBXTimestamp(secondsSinceYearOne: 63_950_000_000)
        let titles = ["Rich entry", "References", "Bare entry", "Edge entry", "Sample login"]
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
