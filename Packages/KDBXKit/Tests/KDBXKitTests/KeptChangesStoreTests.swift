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
        private var _list: [String: VaultStorageError] = [:]
        private var _remove: [String: VaultStorageError] = [:]
        private var _garbled: Set<String> = []
        /// No file can be written there.
        var add: [String: VaultStorageError] { get { lock.withLock { _add } } set { lock.withLock { _add = newValue } } }
        /// No file can be read there.
        var read: [String: VaultStorageError] { get { lock.withLock { _read } } set { lock.withLock { _read = newValue } } }
        /// What is there cannot be listed.
        var list: [String: VaultStorageError] { get { lock.withLock { _list } } set { lock.withLock { _list = newValue } } }
        /// No file there can be removed.
        var remove: [String: VaultStorageError] { get { lock.withLock { _remove } } set { lock.withLock { _remove = newValue } } }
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
        func list() throws(VaultStorageError) -> [VaultBackup] {
            if let error = faults.list[kind] { throw error }
            return try files.list()
        }
        func contents(of backup: VaultBackup) throws(VaultStorageError) -> Data {
            if let error = faults.read[kind] { throw error }
            let contents = try files.contents(of: backup)
            return faults.garbled.contains(kind) ? Data(contents.reversed()) : contents
        }
        func remove(_ backup: VaultBackup) throws(VaultStorageError) {
            if let error = faults.remove[kind] { throw error }
            try files.remove(backup)
        }
    }

    /// A store in a folder that does not exist yet.
    final class Setup {
        let parent = FileManager.default.temporaryDirectory.appending(path: "kadbix-kept-\(UUID().uuidString)")
        let faults = Faults()
        let store: Store
        let row = UUID()
        let open = UUID()
        /// Two versions of a vault's file.
        static let base = Result { try KDBXDatabase.save(KDBXSaveTests.database(), key: KDBXSaveTests.key(), options: .tests()) }
        static let otherBase = Result { try KDBXDatabase.save(KDBXSaveTests.database(), key: KDBXSaveTests.key(), options: .tests()) }

        init() {
            let faults = faults
            // A slash at the end, as `URL.applicationSupportDirectory` and others give: the worst case for a link in its place.
            store = Store(directory: parent.appending(path: "Copies/"), makeFiles: {
                FaultyFiles(files: DirectoryBackupStore(directory: $0), faults: faults)
            })
        }

        deinit { try? FileManager.default.removeItem(at: parent) }

        static func file(_ text: String) -> NewVaultFile { NewVaultFile(contents: Data(text.utf8)) }

        @discardableResult
        func keep(
            _ text: String, base: Result<Data, any Error>? = Setup.base, row: UUID? = nil, open: UUID? = nil, at seconds: Double = 1_000
        ) throws -> Store.KeptCopy {
            try store.keep(
                Self.file(text), base: base?.get(), row: row ?? self.row, open: open ?? self.open, at: Date(timeIntervalSince1970: seconds))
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
        let later = Store(directory: setup.store.directory, writingOptions: .atomic)
        let found = try later.list(row: setup.row)
        #expect(found == [.init(id: setup.open, row: setup.row, copies: [copy])])
        #expect(try later.changes(of: copy) == Data("mine".utf8))
        #expect(try later.base(of: copy) == Setup.base.get())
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
        let second = try setup.keep("second", base: Setup.otherBase, at: 2_000)
        setup.faults.read = [:]
        let copies = try #require(try setup.store.list(row: setup.row).first).copies
        #expect(try copies.map { try setup.store.base(of: $0) } == [Setup.otherBase.get(), Setup.base.get()])
        #expect(copies.first == second)
        try setup.keep("third", base: Setup.otherBase, at: 3_000)
        #expect(try setup.kept() == [["third"]])
        #expect(try setup.files().count == 2)
    }

    @Test("The new changes cannot be written, or read back as other bytes: said, and the older copy is as it was",
          arguments: [true, false], [true, false])
    func olderStaysWhenWriteFails(isWritten: Bool, hasSameBase: Bool) throws {
        let setup = Setup()
        try setup.keep("first")
        let before = try setup.files().map(\.path).sorted()
        if isWritten { setup.faults.garbled = ["changes"] } else { setup.faults.add = ["changes": .noSpace] }
        let expected = isWritten ? VaultStorageError.failed("kept changes not verified") : .noSpace
        #expect(throws: expected) { try setup.keep("second", base: hasSameBase ? Setup.base : Setup.otherBase, at: 2_000) }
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
            #expect(try setup.store.base(of: copy) == Setup.base.get())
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

    @Test("No base, no space for it, clear text in its place, or one that reads back as other bytes: the changes are kept without",
          arguments: ["none", "noSpace", "clearText", "garbled", "garbledForGood"])
    func withoutBase(why: String) throws {
        let setup = Setup()
        if why == "noSpace" { setup.faults.add = ["base": .noSpace] }
        if why.hasPrefix("garbled") { setup.faults.garbled = ["base"] }
        // It cannot be taken away either.
        if why == "garbledForGood" { setup.faults.remove = ["base": .notPermitted] }
        let clearText = Data("<KeePassFile>clear text</KeePassFile>".utf8)
        let copy = try setup.keep("mine", base: why == "none" ? nil : why == "clearText" ? .success(clearText) : Setup.base)
        (setup.faults.add, setup.faults.garbled, setup.faults.remove) = ([:], [], [:])
        #expect(try setup.kept() == [["mine"]])
        #expect(try setup.store.base(of: copy) == nil)
        #expect(try !setup.files().contains { $0.contents == clearText })
        setup.store.sweep()
        #expect(try setup.files().count == 1)
    }

    @Test("The older copies cannot be listed: the new changes are kept all the same")
    func unlistableOlder() throws {
        let setup = Setup()
        try setup.keep("first")
        setup.faults.list = ["changes": .notPermitted]
        let second = try setup.keep("second", at: 2_000)
        #expect(throws: VaultStorageError.notPermitted) { try setup.store.list(row: setup.row) }
        setup.faults.list = [:]
        #expect(try setup.store.list(row: setup.row).first?.copies.first == second)
        #expect(try setup.kept() == [["second", "first"]])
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
}
