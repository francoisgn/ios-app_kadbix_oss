// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import KDBXKit

/// The unsaved changes of a vault in conflict, kept on disk (docs/lots/LOT-044-keep-unsaved.md, #398), on a temporary folder.
/// Synthetic content.
struct KeptChangesStoreTests {
    typealias Store = KeptChangesStore

    /// What goes wrong in the folders of a kind ("changes" or "base"), set by a test while the store is in use.
    final class Faults: @unchecked Sendable {
        private let lock = NSLock()
        private var _add: [String: VaultStorageError] = [:]
        private var _read: [String: VaultStorageError] = [:]
        private var _garbled: Set<String> = []
        /// No file can be written there.
        var add: [String: VaultStorageError] { get { lock.withLock { _add } } set { lock.withLock { _add = newValue } } }
        /// No file can be read there.
        var read: [String: VaultStorageError] { get { lock.withLock { _read } } set { lock.withLock { _read = newValue } } }
        /// Files there read back as other bytes.
        var garbled: Set<String> { get { lock.withLock { _garbled } } set { lock.withLock { _garbled = newValue } } }
    }

    /// Real files, with `Faults`.
    struct FaultyFiles: VaultBackupStore {
        let files: DirectoryBackupStore
        let faults: Faults
        private var kind: String { files.directory.lastPathComponent }

        func add(_ contents: Data, created: Date) throws(VaultStorageError) -> VaultBackup {
            if let error = faults.add[kind] { throw error }
            return try files.add(contents, created: created)
        }
        func list() throws(VaultStorageError) -> [VaultBackup] { try files.list() }
        func contents(of backup: VaultBackup) throws(VaultStorageError) -> Data {
            if let error = faults.read[kind] { throw error }
            let contents = try files.contents(of: backup)
            return faults.garbled.contains(kind) ? Data(contents.reversed()) : contents
        }
        func remove(_ backup: VaultBackup) throws(VaultStorageError) { try files.remove(backup) }
    }

    /// A store in a folder that does not exist yet.
    final class Setup {
        let parent = FileManager.default.temporaryDirectory.appending(path: "kadbix-kept-\(UUID().uuidString)")
        let faults = Faults()
        let store: Store
        let row = UUID()
        let open = UUID()
        static let base = Data("base".utf8)

        init() {
            let faults = faults
            store = Store(directory: parent.appending(path: "Copies"), makeFiles: {
                FaultyFiles(files: DirectoryBackupStore(directory: $0), faults: faults)
            })
        }

        deinit { try? FileManager.default.removeItem(at: parent) }

        static func file(_ text: String) -> NewVaultFile { NewVaultFile(contents: Data(text.utf8)) }

        @discardableResult
        func keep(
            _ text: String, base: Data? = Setup.base, row: UUID? = nil, open: UUID? = nil, at seconds: Double = 1_000
        ) throws(VaultStorageError) -> Store.KeptCopy {
            try store.keep(
                Self.file(text), base: base, row: row ?? self.row, open: open ?? self.open, at: Date(timeIntervalSince1970: seconds))
        }

        /// The changes kept for a row: one list per open, the oldest first; in each, the newest first.
        func kept(row: UUID? = nil) throws -> [[String]] {
            try store.list(row: row ?? self.row).map { open in
                try open.copies.map { String(bytes: try store.changes(of: $0), encoding: .utf8) ?? "?" }
            }
        }

        /// Every path under the store's folder, relative to it.
        func paths() -> [String] {
            FileManager.default.enumerator(atPath: store.directory.path(percentEncoded: false))?.compactMap { $0 as? String } ?? []
        }

        /// The files among them.
        func files() throws -> [(path: String, contents: Data)] {
            try paths().compactMap { path in
                let url = store.directory.appending(path: path)
                guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { return nil }
                return (path, try Data(contentsOf: url))
            }
        }
    }

    // MARK: Keeping

    @Test("The changes and their base are kept and read again, by another store on the same folder too")
    func keepsBoth() throws {
        let setup = Setup()
        #expect(try setup.store.list(row: setup.row).isEmpty)
        let copy = try setup.keep("mine")
        #expect(copy.created == Date(timeIntervalSince1970: 1_000))
        let later = Store(directory: setup.store.directory)
        let found = try later.list(row: setup.row)
        #expect(found == [.init(id: setup.open, row: setup.row, copies: [copy])])
        #expect(try later.changes(of: copy) == Data("mine".utf8))
        #expect(try later.base(of: copy) == Setup.base)
        #expect(try later.list(row: UUID()).isEmpty)
    }

    @Test("A replacement: the older changes go once the new ones were read back; the same base is not written twice")
    func replacesAfterReadingBack() throws {
        let setup = Setup()
        try setup.keep("first")
        let before = try #require(try setup.files().first { $0.path.contains("/base/") }).path
        try setup.keep("second", at: 2_000)
        #expect(try setup.kept() == [["second"]])
        #expect(try setup.files().count == 2)
        #expect(try setup.files().contains { $0.path == before })
    }

    @Test("Another base: a copy of its own, and the older one goes whole; changes are never beside a base that is not theirs")
    func otherBase() throws {
        let setup = Setup()
        try setup.keep("first")
        setup.faults.read = ["changes": .notPermitted]
        let second = try setup.keep("second", base: Data("other".utf8), at: 2_000)
        setup.faults.read = [:]
        let copies = try #require(try setup.store.list(row: setup.row).first).copies
        #expect(try copies.map { try setup.store.base(of: $0) } == [Data("other".utf8), Setup.base])
        #expect(copies.first == second)
        try setup.keep("third", base: Data("other".utf8), at: 3_000)
        #expect(try setup.kept() == [["third"]])
        #expect(try setup.files().count == 2)
    }

    @Test("The new changes cannot be written, or read back as other bytes: said, and the older copy is as it was",
          arguments: [true, false], ["base", "other"])
    func olderStaysWhenWriteFails(isWritten: Bool, base: String) throws {
        let setup = Setup()
        try setup.keep("first")
        let before = try setup.files().map(\.path).sorted()
        if isWritten { setup.faults.garbled = ["changes"] } else { setup.faults.add = ["changes": .noSpace] }
        let expected = isWritten ? VaultStorageError.failed("kept changes not verified") : .noSpace
        #expect(throws: expected) { try setup.keep("second", base: Data(base.utf8), at: 2_000) }
        (setup.faults.garbled, setup.faults.add) = ([], [:])
        #expect(try setup.kept() == [["first"]])
        #expect(try setup.files().map(\.path).sorted() == before)
    }

    @Test("Nothing can be read back now (the device is locked): both stay, the newest first, each with its base")
    func unreadableNowKeepsBoth() throws {
        let setup = Setup()
        try setup.keep("first")
        setup.faults.read = ["changes": .notPermitted, "base": .notPermitted]
        try setup.keep("second", at: 2_000)
        setup.faults.read = [:]
        #expect(try setup.kept() == [["second", "first"]])
        for copy in try #require(try setup.store.list(row: setup.row).first).copies {
            #expect(try setup.store.base(of: copy) == Setup.base)
        }
        try setup.keep("third", at: 3_000)
        #expect(try setup.kept() == [["third"]])
        #expect(try setup.files().count == 2)
    }

    @Test("The clock was set back: the last one kept is still the newest")
    func clockSetBack() throws {
        let setup = Setup()
        try setup.keep("first", at: 5_000)
        setup.faults.read = ["changes": .notPermitted]
        try setup.keep("second", at: 1_000)
        setup.faults.read = [:]
        #expect(try setup.kept() == [["second", "first"]])
    }

    @Test("No base, no space for it, or one that reads back as other bytes: the changes are kept without one",
          arguments: ["none", "noSpace", "garbled"])
    func withoutBase(why: String) throws {
        let setup = Setup()
        if why == "noSpace" { setup.faults.add = ["base": .noSpace] }
        if why == "garbled" { setup.faults.garbled = ["base"] }
        let copy = try setup.keep("mine", base: why == "none" ? nil : Setup.base)
        (setup.faults.add, setup.faults.garbled) = ([:], [])
        #expect(try setup.kept() == [["mine"]])
        #expect(try setup.store.base(of: copy) == nil)
    }

    @Test("A base that is there and cannot be read is an error, not the absence of one")
    func unreadableBase() throws {
        let setup = Setup()
        let copy = try setup.keep("mine")
        setup.faults.read = ["base": .notPermitted]
        #expect(throws: VaultStorageError.notPermitted) { try setup.store.base(of: copy) }
    }

    @Test("Two opens of one vault (two windows): neither replaces the other; the oldest is listed first")
    func twoOpens() throws {
        let setup = Setup()
        let other = UUID()
        try setup.keep("late", at: 2_000)
        try setup.keep("early", open: other, at: 1_000)
        #expect(try setup.kept() == [["early"], ["late"]])
        #expect(try setup.store.list(row: setup.row).map(\.id) == [other, setup.open])
        try setup.store.remove(row: setup.row, open: other)
        #expect(try setup.kept() == [["late"]])
    }

    // MARK: Going away

    @Test("Removed with its open or its row: no file is left, other rows stay; again, nothing to do")
    func removedWithItsRow() throws {
        let setup = Setup()
        let other = UUID()
        try setup.keep("other", row: other)
        try setup.keep("mine")
        try setup.store.remove(row: setup.row, open: setup.open)
        #expect(!setup.paths().contains { $0.contains(setup.row.uuidString) })
        try setup.keep("mine")
        try setup.keep("second window", open: UUID())
        for _ in 0..<2 { try setup.store.remove(row: setup.row) }
        #expect(!setup.paths().contains { $0.contains(setup.row.uuidString) })
        #expect(try setup.kept(row: other) == [["other"]])
    }

    @Test("A row that becomes another one takes its copies along, one kept under the old name since included")
    func followsItsRow() throws {
        let setup = Setup()
        let new = UUID()
        try setup.keep("theirs", row: new, open: UUID(), at: 500)
        try setup.keep("first")
        try setup.store.move(row: setup.row, to: new)
        #expect(try setup.kept(row: new) == [["theirs"], ["first"]])
        // A save that started before the move still names the old row.
        try setup.keep("second", at: 2_000)
        try setup.store.move(row: setup.row, to: new)
        #expect(try setup.kept(row: new) == [["theirs"], ["second", "first"]])
        #expect(!setup.paths().contains { $0.contains(setup.row.uuidString) })
        try setup.store.move(row: new, to: new)
        try setup.store.move(row: UUID(), to: new)
        #expect(try setup.kept(row: new).count == 2)
    }

    @Test("The sweep removes the rows that are gone and a copy cut short before its changes; whole copies and other files stay")
    func halfWrittenIsSwept() throws {
        let setup = Setup()
        let gone = UUID()
        try setup.keep("mine")
        try setup.keep("gone", row: gone)
        let half = setup.store.directory.appending(path: "\(setup.row)/\(UUID())/\(UUID())/base")
        _ = try DirectoryBackupStore(directory: half).add(Setup.base, created: Date())
        let note = setup.store.directory.appending(path: "note.txt")
        try Data([1]).write(to: note)
        // Not listed, even before the sweep.
        #expect(try setup.kept() == [["mine"]])
        setup.store.sweep(keeping: [setup.row])
        #expect(try setup.kept() == [["mine"]])
        #expect(try setup.files().count == 3)
        #expect(FileManager.default.fileExists(atPath: note.path(percentEncoded: false)))
        #expect(!setup.paths().contains { $0.contains(gone.uuidString) })
        Store(directory: setup.parent.appending(path: "missing")).sweep(keeping: [])
    }

    // MARK: What is on disk

    @Test("A real vault: no secret, no title and no name in any file or path, and the copy opens with the vault's key only")
    func noClearText() throws {
        let setup = Setup()
        let secrets = ["KeptSecretPassword", "KeptEntryTitle", "KeptVaultName"]
        let key = try KDBXSaveTests.key()
        var database = try KDBXSaveTests.database()
        database.meta.databaseName = secrets[2]
        let base = try KDBXDatabase.save(database, key: key, options: .tests())
        var entry = KDBXSaveTests.entry(secrets[1])
        entry.fields.append(EntryField(key: "Kept", value: .plain(secrets[0])))
        database.root.entries.append(entry)
        let copy = try setup.store.keep(
            VaultWriter.prepare(database, key: key, options: .tests()), base: base, row: setup.row, open: setup.open)
        let files = try setup.files()
        #expect(files.count == 2)
        for secret in secrets {
            for encoding in [String.Encoding.utf8, .utf16LittleEndian] {
                let bytes = try #require(secret.data(using: encoding))
                #expect(!files.contains { $0.contents.range(of: bytes) != nil })
            }
        }
        // Each step of a path is an identifier, or a word of the store's own.
        for name in setup.paths().flatMap({ $0.split(separator: "/") }) {
            let isOurs = UUID(uuidString: String(name)) != nil || ["changes", "base"].contains(name)
                || name.wholeMatch(of: /backup-\d+-[0-9A-F-]{36}\.kdbx/) != nil
            #expect(isOurs, "\(name)")
        }
        let reopened = try KDBXDatabase.open(setup.store.changes(of: copy), key: key, options: .tests())
        #expect(ModelDump.text(reopened).contains(secrets[1]))
        #expect(throws: KDBXError.self) {
            try KDBXDatabase.open(setup.store.changes(of: copy), key: CompositeKey(password: "other", keyFile: nil), options: .tests())
        }
    }
}
