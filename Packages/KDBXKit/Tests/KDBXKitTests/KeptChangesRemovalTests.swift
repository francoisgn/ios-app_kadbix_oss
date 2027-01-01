// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import KDBXKit

/// How kept changes go away, and what is on disk meanwhile (#398).
extension KeptChangesStoreTests {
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

    @Test("The sweep removes a copy cut short before its changes and a removal cut short; whole copies and other files stay")
    func halfWrittenIsSwept() throws {
        let setup = Setup()
        try setup.keep("mine")
        let half = setup.store.directory.appending(path: "\(setup.row)/\(UUID())/\(UUID())/base")
        _ = try DirectoryBackupStore(directory: half).add(Setup.base.get(), created: Date())
        // The app was closed between the rename and the deletion.
        let other = UUID()
        try setup.keep("given up", row: other)
        let removed = setup.store.directory.appending(path: "removed-\(UUID())")
        try FileManager.default.moveItem(at: setup.store.directory.appending(path: other.uuidString), to: removed)
        for name in ["note.txt", "removed-note"] { try Data([1]).write(to: setup.store.directory.appending(path: name)) }
        // Neither counts, even before the sweep.
        #expect(try setup.kept() == [["mine"]])
        #expect(try setup.store.rows() == [setup.row])
        setup.store.sweep()
        #expect(try setup.kept() == [["mine"]])
        #expect(try setup.files().count == 4)
        #expect(setup.paths().filter { !$0.contains("/") }.sorted() == [setup.row.uuidString, "note.txt", "removed-note"].sorted())
        Store(directory: setup.parent.appending(path: "missing"), writingOptions: .atomic).sweep()
    }

    @Test("A move that was never finished: the sweep leaves the changes, the old row is listed, and the move can be made again")
    func orphanStays() throws {
        let setup = Setup()
        let new = UUID()
        try setup.keep("mine")
        try setup.keep("second", open: UUID(), at: 2_000)
        // The first open was moved, then the app was closed.
        try FileManager.default.createDirectory(
            at: setup.store.directory.appending(path: new.uuidString), withIntermediateDirectories: true)
        let path = "/\(setup.open)"
        try FileManager.default.moveItem(
            at: setup.store.directory.appending(path: setup.row.uuidString + path),
            to: setup.store.directory.appending(path: new.uuidString + path))
        setup.store.sweep()
        #expect(try setup.store.rows() == [setup.row, new])
        try setup.store.move(row: setup.row, to: new)
        #expect(try setup.store.rows() == [new])
        #expect(try setup.kept(row: new) == [["mine"], ["second"]])
    }

    @Test("Changes that cannot be listed now are not swept: they are not known to be absent")
    func unlistableIsNotSwept() throws {
        let setup = Setup()
        try setup.keep("mine")
        setup.faults.list = ["changes": .notPermitted]
        setup.store.sweep()
        #expect(throws: VaultStorageError.notPermitted) { try setup.store.rows() }
        setup.faults.list = [:]
        #expect(try setup.kept() == [["mine"]])
    }

    @Test("A link in the place of a folder is not followed: nothing is read, written or removed where it leads",
          arguments: ["store", "row", "open", "copy", "changes", "base"])
    func linksRefused(level: String) throws {
        let (setup, outside) = (Setup(), Setup())
        let copy = try outside.keep("theirs", row: setup.row, open: setup.open)
        let before = try outside.files().map(\.path).sorted()
        // The same path in both stores, down to the level of the link.
        let parts = [setup.row.uuidString, setup.open.uuidString, copy.folder.lastPathComponent, level]
        let depth = ["store": 0, "row": 1, "open": 2, "copy": 3][level] ?? 4
        func place(in setup: Setup) -> URL { parts.prefix(depth).reduce(setup.parent.appending(path: "Copies")) { $0.appending(path: $1) } }
        let link = place(in: setup)
        try FileManager.default.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: place(in: outside))
        #expect((try? setup.store.rows())?.isEmpty != false)
        #expect((try? setup.store.list(row: setup.row))?.isEmpty != false)
        let linked = Store.KeptCopy(folder: parts.prefix(3).reduce(setup.store.directory) { $0.appending(path: $1) }, changes: copy.changes)
        #expect((try? setup.store.changes(of: linked)) == nil)
        #expect((try? setup.store.base(of: linked)) == nil)
        // A removal cut short, where the link of the store leads.
        let removed = outside.store.directory.appending(path: "removed-\(UUID())")
        try FileManager.default.createDirectory(at: removed, withIntermediateDirectories: true)
        // Refused, or written beside the link.
        _ = try? setup.keep("mine", at: 2_000)
        setup.store.sweep()
        try? setup.store.move(row: setup.row, to: UUID())
        try? setup.store.remove(row: setup.row, open: setup.open)
        #expect(try outside.files().map(\.path).sorted() == before)
        // The link of a row goes, not what it leads to.
        if level == "store" {
            #expect(throws: VaultStorageError.self) { try setup.store.remove(row: setup.row) }
        } else {
            try setup.store.remove(row: setup.row)
        }
        #expect(FileManager.default.fileExists(atPath: removed.path(percentEncoded: false)))
        #expect(try outside.files().map(\.path).sorted() == before)
        #expect(try outside.kept(row: setup.row) == [["theirs"]])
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
