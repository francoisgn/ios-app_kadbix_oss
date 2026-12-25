// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import KDBXKit

/// Saving a database as KDBX 4.x (LOT-013 part 2): written, read back by `KDBXDatabase.open` to the same model; version
/// by KDBX-NOTES G8; KDBX 3.1 upgraded only on request (`format.kdbx31_save`); pool deduplicated (G6); unknown header
/// fields kept (G4) in ascending ID order (G5); fresh randomness on every save.
struct KDBXSaveTests {
    /// AES-KDF with few rounds: the tests are about the file, not the KDF's cost.
    static func cheapKDF(rounds: UInt64 = 64) throws -> VariantDictionary {
        try VariantDictionary(items: [
            .init(key: "$UUID", value: .bytes(KDFParameters.aesKDFUUID)),
            .init(key: "R", value: .uint64(rounds)),
            .init(key: "S", value: .bytes([UInt8](repeating: 7, count: 32)))
        ])
    }

    static func settings(_ cipher: KDBXSaveSettings.Cipher = .chaCha20, compression: OuterHeader.CompressionAlgorithm = .gzip) throws
        -> KDBXSaveSettings {
        KDBXSaveSettings(cipher: cipher, compression: compression, kdfParameters: try cheapKDF())
    }

    static func key() throws -> CompositeKey {
        try CompositeKey(password: "correct horse", keyFile: nil)
    }

    static func entry(_ title: String, binaries: [EntryBinary] = []) -> Entry {
        Entry(uuid: UUID(), fields: [
            EntryField(key: "Title", value: .plain(title)),
            EntryField(key: "Password", value: .protected(SecretBytes(Array("pw-\(title)".utf8))))
        ], binaries: binaries)
    }

    static func database(version: FormatVersion = .init(major: 4, minor: 0), settings: KDBXSaveSettings? = nil) throws -> Database {
        var root = Group(uuid: UUID(), name: "Root")
        root.entries = [entry("one"), entry("two")]
        return Database(
            formatVersion: version, meta: Meta(), root: root, deletedObjects: [], binaries: [], unknown: UnknownXML(),
            saveSettings: try settings ?? Self.settings())
    }

    static func header(_ data: Data) throws -> OuterHeader {
        try OuterHeader(bytes: data)
    }

    @Test("Each cipher and compression: saved, opened with the key, same model, 4.0", arguments: [
        (KDBXSaveSettings.Cipher.aes256, OuterHeader.CompressionAlgorithm.gzip), (.aes256, .none), (.chaCha20, .gzip), (.chaCha20, .none)
    ])
    func roundTrip(cipher: KDBXSaveSettings.Cipher, compression: OuterHeader.CompressionAlgorithm) throws {
        let database = try Self.database(settings: Self.settings(cipher, compression: compression))
        let data = try KDBXDatabase.save(database, key: Self.key(), options: .tests())
        let reopened = try KDBXDatabase.open(data, key: Self.key(), options: .tests())
        #expect(ModelDump.text(reopened) == ModelDump.text(database))
        #expect(reopened.formatVersion == FormatVersion(major: 4, minor: 0))
        #expect(reopened.saveSettings?.cipher == cipher)
        #expect(reopened.saveSettings?.compression == compression)
        let wrongKey = try CompositeKey(password: "wrong", keyFile: nil)
        #expect(throws: KDBXError.wrongKeyOrCorrupted) { try KDBXDatabase.open(data, key: wrongKey, options: .tests()) }
    }

    @Test("G8: 4.0 unless a 4.1 feature is used; a 4.1 file stays 4.1; 4.2 refused; 3.1 only as an upgrade")
    func versionChoice() throws {
        let v40 = FormatVersion(major: 4, minor: 0), v41 = FormatVersion(major: 4, minor: 1)
        let base = try Self.database()
        func version(_ change: (inout Database) -> Void, options: KDBXSaveOptions = .tests()) throws -> FormatVersion {
            var database = base
            change(&database)
            return try KDBXDatabase.outputVersion(for: database, upgradesKDBX3: options.upgradesKDBX3)
        }
        let item = CustomDataItem(key: "k", value: "v", lastModificationTime: KDBXTimestamp(secondsSinceYearOne: 1))
        #expect(try version { _ in } == v40)
        #expect(try version { $0.root.previousParentGroup = UUID(); $0.root.entries[0].previousParentGroup = UUID() } == v40)
        #expect(try version { $0.root.entries[0].tags = "entry tags exist since 2.x" } == v40)
        #expect(try version { $0.root.entries[0].qualityCheck = true } == v40)
        #expect(try version { $0.meta.customData = [CustomDataItem(key: "k", value: "v")] } == v40)
        #expect(try version { $0.meta.customIcons = [CustomIcon(uuid: UUID(), data: [1])] } == v40)
        #expect(try version { $0.root.groups = [Group(uuid: UUID(), tags: "t")] } == v41)
        #expect(try version { $0.root.entries[0].qualityCheck = false } == v41)
        #expect(try version { $0.root.entries[0].history = [Entry(uuid: UUID(), qualityCheck: false)] } == v41)
        #expect(try version { $0.meta.customIcons = [CustomIcon(uuid: UUID(), data: [1], name: "n")] } == v41)
        #expect(try version {
            $0.meta.customIcons = [CustomIcon(uuid: UUID(), data: [1], lastModificationTime: KDBXTimestamp(secondsSinceYearOne: 1))]
        } == v41)
        #expect(try version { $0.meta.customData = [item] } == v41)
        #expect(try version { $0.root.entries[0].customData = [item] } == v41)
        #expect(try version { $0.formatVersion = v41 } == v41)
        #expect(throws: KDBXSaveError.versionNotWritable(.init(major: 4, minor: 2))) {
            try version { $0.formatVersion = .init(major: 4, minor: 2) }
        }
        #expect(throws: KDBXSaveError.kdbx3RequiresUpgrade) { try version { $0.formatVersion = .init(major: 3, minor: 1) } }
        #expect(try version({ $0.formatVersion = .init(major: 3, minor: 1) }, options: .tests(upgradesKDBX3: true)) == v40)
    }

    @Test("A 4.1 feature is written as 4.1 and read back")
    func writes41() throws {
        var database = try Self.database()
        database.root.entries[0].qualityCheck = false
        let reopened = try KDBXDatabase.reopened(database, key: Self.key())
        #expect(reopened.formatVersion == FormatVersion(major: 4, minor: 1))
        #expect(reopened.root.entries[0].qualityCheck == false)
    }

    @Test("G6: identical binaries merged, references renumbered, unreferenced and protected ones kept apart")
    func poolDeduplication() throws {
        var database = try Self.database()
        let pool: [[UInt8]] = [[0, 1, 2], [0, 3], [1, 1, 2], [0, 1, 2], [0, 9]] // flags, then content
        database.binaries = pool.map { InnerBinary(flags: $0[0], content: Array($0.dropFirst())) }
        let refs = [0, 2, 3, 1, 7]
        database.root.entries[0].binaries = refs.map { EntryBinary(key: "f\($0)", ref: $0) }
        database.root.entries[1].history = [Self.entry("old", binaries: [EntryBinary(key: "h", ref: 3)])]
        let reopened = try KDBXDatabase.reopened(database, key: Self.key())
        #expect(reopened.binaries.map(\.content) == [[1, 2], [3], [1, 2], [9]])
        #expect(reopened.binaries.map(\.flags) == [0, 0, 1, 0])
        #expect(reopened.root.entries[0].binaries.map(\.ref) == [0, 2, 0, 1, 6])
        #expect(reopened.root.entries[1].history[0].binaries.map(\.ref) == [0])
        // Each reference still names the same content.
        for (old, new) in zip(refs, reopened.root.entries[0].binaries) where old < database.binaries.count {
            #expect(reopened.binary(new)?.content == database.binaries[old].content)
        }
    }

    @Test("G4, G5: unknown outer and inner header fields kept, outer fields in ascending ID order, legacy IDs dropped")
    func unknownHeaderFields() throws {
        var settings = try Self.settings()
        settings.unknownOuterFields = [HeaderField(id: 200, value: [1]), HeaderField(id: 1, value: Array("comment".utf8)),
                                       HeaderField(id: 200, value: [2])]
        settings.unknownInnerFields = [HeaderField(id: 9, value: [4, 5])]
        settings.publicCustomData = try VariantDictionary(items: [.init(key: "plugin", value: .string("x"))])
        let data = try KDBXDatabase.save(Self.database(settings: settings), key: Self.key(), options: .tests())
        let header = try Self.header(data)
        #expect(header.fields.map(\.id) == [1, 2, 3, 4, 7, 11, 12, 200, 200, 0])
        #expect(header.fields.last?.value == [0x0D, 0x0A, 0x0D, 0x0A])
        let reopened = try KDBXDatabase.open(data, key: Self.key(), options: .tests())
        #expect(reopened.saveSettings?.unknownOuterFields == settings.unknownOuterFields.sorted { $0.id < $1.id })
        #expect(reopened.saveSettings?.unknownInnerFields == settings.unknownInnerFields)
        #expect(reopened.saveSettings?.publicCustomData == settings.publicCustomData)
    }

    @Test("Every save draws a fresh master seed, IV, KDF seed and inner stream key")
    func freshRandomness() throws {
        let database = try Self.database()
        let first = try KDBXDatabase.save(database, key: Self.key(), options: .tests())
        let second = try KDBXDatabase.save(database, key: Self.key(), options: .tests())
        let (one, two) = (try Self.header(first), try Self.header(second))
        #expect(one.masterSeed != two.masterSeed)
        #expect(one.encryptionIV != two.encryptionIV)
        #expect(one.kdfParameters?["S"] != two.kdfParameters?["S"])
        #expect(one.kdfParameters?["S"] != database.saveSettings?.kdfParameters["S"])
        #expect(one.kdfParameters?["R"] == database.saveSettings?.kdfParameters["R"])
        let keys = try [first, second].map { data in
            try KDBXFile.decryptPayload(from: data, key: Self.key(), options: .tests()).innerHeader().streamKey
        }
        #expect(keys[0] != keys[1])
        #expect(keys[0].count == 64)
    }

    /// A file assembled by hand around `plaintext`, with its layout and keys (AES-KDF, one round).
    struct Assembled {
        let file: [UInt8]
        let layout: KDBXDatabase.FileLayout
        let keys: KDBX4Keys
    }

    static func assembled(_ plaintext: [UInt8]) throws -> Assembled {
        let layout = KDBXDatabase.FileLayout(
            version: .init(major: 4, minor: 0), settings: try settings(.aes256), fileSeed: [UInt8](repeating: 1, count: 32),
            iv: [UInt8](repeating: 2, count: 16))
        let parameters = try KDFParameters.tests(dictionary: layout.settings.kdfParameters)
        let keys = KDBX4Keys(seed: layout.fileSeed, transformedKey: try parameters.transform(key().rawKey, shouldCancel: { false }))
        return Assembled(file: try KDBXDatabase.assemble(plaintext, layout: layout, keys: keys), layout: layout, keys: keys)
    }

    @Test("ADR 0004: read-back refuses a header the keys do not match, a bad hash, a damaged block, another payload, junk")
    func verification() throws {
        let saved = try KDBXDatabase.save(Self.database(), key: Self.key(), options: .tests())
        let plaintext = try KDBXFile.decryptPayload(from: saved, key: Self.key(), options: .tests()).bytes
        let census = DatabaseCensus(try KDBXDatabase.open(saved, key: Self.key(), options: .tests()))
        let assembled = try Self.assembled(plaintext)
        let (file, layout, keys) = (assembled.file, assembled.layout, assembled.keys)
        func verify(_ file: [UInt8], _ layout: KDBXDatabase.FileLayout, plaintext: [UInt8] = plaintext) throws {
            try KDBXDatabase.verify(
                file, layout: layout, keys: keys, expected: .init(plaintext: plaintext, census: census), options: .tests())
        }
        try verify(file, layout)
        #expect(throws: KDBXSaveError.verification(.payloadCorrupted)) { try verify(file, layout, plaintext: plaintext + [0]) }
        // ADR 0004 "verify the new bytes": a file that decrypts and parses but does not hold the model (here another
        // database's census: same shape, other UUIDs) is refused.
        let other = DatabaseCensus(try Self.database())
        #expect(throws: KDBXSaveError.structureMismatch) {
            try KDBXDatabase.verify(
                file, layout: layout, keys: keys, expected: .init(plaintext: plaintext, census: other), options: .tests())
        }
        let otherSeed = KDBXDatabase.FileLayout(
            version: layout.version, settings: layout.settings, fileSeed: [UInt8](repeating: 9, count: 32), iv: layout.iv)
        #expect(throws: KDBXSaveError.verification(.headerCorrupted)) { try verify(file, otherSeed) }
        var settings = layout.settings
        settings.kdfParameters = try Self.cheapKDF(rounds: 65)
        let otherKDF = KDBXDatabase.FileLayout(version: layout.version, settings: settings, fileSeed: layout.fileSeed, iv: layout.iv)
        #expect(throws: KDBXSaveError.verification(.headerCorrupted)) { try verify(file, otherKDF) }
        let headerEnd = try OuterHeader(bytes: file).byteRange.upperBound
        var badHash = file
        badHash[headerEnd] ^= 1
        #expect(throws: KDBXSaveError.verification(.headerCorrupted)) { try verify(badHash, layout) }
        var damaged = file
        damaged[damaged.count - 40] ^= 1
        #expect(throws: KDBXSaveError.self) { try verify(damaged, layout) }
        // Consistent all the way down, but the payload is not an inner header and a document.
        let garbage: [UInt8] = [1, 2, 3]
        let junk = try Self.assembled(garbage)
        #expect(throws: KDBXSaveError.verification(.innerHeader(.truncated))) { try verify(junk.file, junk.layout, plaintext: garbage) }
    }

    @Test("Deep trees: refused beyond the read-back depth, saved within raised limits, on a 512 KiB caller stack")
    func readBackLimits() throws {
        var database = try Self.database()
        var group = Group(uuid: UUID(), name: "deepest")
        for level in 0..<300 { group = Group(uuid: UUID(), name: "level \(level)", groups: [group]) }
        database.root.groups = [group]
        #expect(throws: KDBXSaveError.tooDeep(304)) { try KDBXDatabase.save(database, key: Self.key(), options: .tests()) }
        let options = KDBXOpenOptions.tests(maximumXMLDepth: 1_000)
        let frozen = database
        // The caller's thread has the small stack of a secondary thread on Apple platforms (512 KiB): the writer's
        // recursion must not depend on it (macOS CI crashed with SIGBUS before the writer got its own thread).
        let data = try Self.onSmallStack { try KDBXDatabase.save(frozen, key: Self.key(), options: .tests(readBack: options)) }
        #expect(try KDBXDatabase.open(data, key: Self.key(), options: options).root.groups.count == 1)
    }

    /// Runs `body` on a thread with a 512 KiB stack and waits for it.
    static func onSmallStack<T: Sendable>(_ body: @escaping @Sendable () throws -> T) throws -> T {
        try onStack(bytes: 512 * 1_024, body)
    }

    /// Runs `body` on a thread with a stack of `bytes` and waits for it.
    static func onStack<T: Sendable>(bytes: Int, _ body: @escaping @Sendable () throws -> T) throws -> T {
        let box = SmallStackBox<T>()
        let done = DispatchSemaphore(value: 0)
        let thread = Thread {
            box.result = Result { try body() }
            done.signal()
        }
        thread.stackSize = bytes
        thread.start()
        done.wait()
        return try #require(box.result).get()
    }

    @Test("Unknown header fields with an ID the format defines are refused")
    func definedFieldIDs() throws {
        for (outer, inner) in [([HeaderField(id: 4, value: [1])], []), ([], [HeaderField(id: 3, value: [0, 1])])] {
            var settings = try Self.settings()
            settings.unknownOuterFields = outer
            settings.unknownInnerFields = inner
            #expect(throws: KDBXSaveError.definedFieldID(outer.first?.id ?? 3)) {
                try KDBXDatabase.save(Self.database(settings: settings), key: Self.key(), options: .tests())
            }
        }
    }

    @Test("Refusals: no settings, cancelled KDF")
    func refusals() throws {
        var database = try Self.database()
        #expect(throws: KDBXSaveError.cancelled) {
            try KDBXDatabase.save(database, key: Self.key(), options: .tests(shouldCancel: { true }))
        }
        database.saveSettings = nil
        #expect(throws: KDBXSaveError.noSettings) { try KDBXDatabase.save(database, key: Self.key(), options: .tests()) }
    }

    @Test("format.kdbx31_save: a KDBX 3.1 database is refused, then upgraded to 4.0 on request with the same model")
    func kdbx31Upgrade() throws {
        var database = try Database(payload: DatabaseFixtureTests.kdbx31Payload(), options: .tests())
        let settings = try #require(database.saveSettings)
        let header = try OuterHeader(bytes: KDBX3FileTests.password.data())
        let legacy = try #require(header.legacy)
        #expect(settings.cipher == .aes256)
        #expect(settings.kdfParameters["$UUID"] == .bytes(KDFParameters.aesKDFUUID))
        #expect(settings.kdfParameters["R"] == .uint64(legacy.transformRounds))
        #expect(settings.unknownOuterFields.allSatisfy { $0.id == 1 || $0.id > 12 })
        let fileKey = try KDBX3FileTests.password.key()
        #expect(throws: KDBXSaveError.kdbx3RequiresUpgrade) { try KDBXDatabase.save(database, key: fileKey, options: .tests()) }
        database.saveSettings?.kdfParameters = try Self.cheapKDF() // the file's rounds take seconds on Linux
        let key = try KDBX3FileTests.password.key()
        let reopened = try KDBXDatabase.reopened(database, key: key, options: .tests(upgradesKDBX3: true))
        #expect(reopened.formatVersion.major == 4)
        database.meta.headerHash = nil // KDBX 3.1 only, never written
        #expect(ModelDump.text(reopened) == ModelDump.text(database))
        #expect(reopened.binaries.map(\.content) == database.binaries.map(\.content))
    }
}

/// Every reference file KDBXKit opens (KeePassXC 2.7.10, KeePass 2.62): saved with its own settings and key, opened
/// again to the same model, same cipher, compression and KDF, version by G8.
struct KDBXSaveFixtureTests {
    @Test("Reference files: saved and opened again to the same model and settings", arguments: ReferenceFixtureTests.files)
    func referenceSave(file: ReferenceFixtureTests.File) throws {
        guard let original = try ReferenceFixtureTests.open(file) else { return }
        let key = try ReferenceFixtureTests.key(file)
        let data = try KDBXDatabase.save(original, key: key, options: .tests())
        let reopened = try KDBXDatabase.open(data, key: key, options: .tests())
        var expected = original
        expected.compactPool()
        #expect(ModelDump.text(reopened) == ModelDump.text(expected))
        #expect(reopened.binaries.map(\.content) == expected.binaries.map(\.content))
        #expect(reopened.binaries.map(\.flags) == expected.binaries.map(\.flags))
        #expect(reopened.formatVersion == (try KDBXDatabase.outputVersion(for: original)))
        if file.writer == "keepass-2.62" {
            // KeePass 2.62 follows G8 itself: the same version comes back.
            #expect(reopened.formatVersion == original.formatVersion)
        }
        #expect(reopened.formatVersion >= original.formatVersion)
        let (before, after) = (try #require(original.saveSettings), try #require(reopened.saveSettings))
        #expect(after.cipher == before.cipher)
        #expect(after.compression == before.compression)
        #expect(after.kdfParameters.items.map(\.key) == before.kdfParameters.items.map(\.key))
        #expect(after.kdfParameters.items.filter { $0.key != "S" } == before.kdfParameters.items.filter { $0.key != "S" })
        #expect(after.publicCustomData == before.publicCustomData)
        #expect(after.unknownOuterFields == before.unknownOuterFields)
        #expect(after.unknownInnerFields == before.unknownInnerFields)
    }
}

/// The result of `KDBXSaveTests.onSmallStack`'s thread: written before the semaphore is signalled, read after the wait.
final class SmallStackBox<T: Sendable>: @unchecked Sendable {
    var result: Result<T, any Error>?
}
