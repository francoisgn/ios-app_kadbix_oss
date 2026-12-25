// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import KDBXKit

/// The folder-backed backup store (docs/DECISIONS.md `storage.backups_in_engine`), on a temporary folder: the
/// `VaultBackupStore` contract (unique ids, `add` never overwrites, `contents(of:)` gives the bytes added).
struct DirectoryBackupStoreTests {
    /// A folder that does not exist yet, inside a temporary parent removed by `cleanUp`.
    static func directory() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "kadbix-backups-\(UUID().uuidString)").appending(path: "vault")
    }

    static func cleanUp(_ directory: URL) {
        try? FileManager.default.removeItem(at: directory.deletingLastPathComponent())
    }

    @Test("Add creates the folder; list by date with sizes; contents; remove; other files in the folder ignored")
    func roundTrip() throws {
        let directory = Self.directory()
        defer { Self.cleanUp(directory) }
        let store = DirectoryBackupStore(directory: directory)
        #expect(try store.list().isEmpty)
        let first = try store.add(Data([1, 2, 3]), created: Date(timeIntervalSince1970: 2_000.25))
        let second = try store.add(Data([4]), created: Date(timeIntervalSince1970: 1_000))
        try Data([9]).write(to: directory.appending(path: "notes.txt"))
        try Data([9]).write(to: directory.appending(path: "backup-12-not-a-uuid.kdbx"))
        #expect(try store.list() == [second, first])
        #expect(try store.list().map(\.size) == [1, 3])
        #expect(first.created == Date(timeIntervalSince1970: 2_000.25))
        #expect(try store.contents(of: first) == Data([1, 2, 3]))
        try store.remove(second)
        #expect(try store.list() == [first])
        #expect(throws: VaultStorageError.notFound) { try store.contents(of: second) }
        #expect(throws: VaultStorageError.notFound) { try store.remove(second) }
    }

    @Test("Ids are unique: two backups at the same instant with the same bytes are two files")
    func uniqueIDs() throws {
        let directory = Self.directory()
        defer { Self.cleanUp(directory) }
        let store = DirectoryBackupStore(directory: directory)
        let date = Date(timeIntervalSince1970: 3_000)
        let one = try store.add(Data([1]), created: date)
        let two = try store.add(Data([1]), created: date)
        #expect(one.id != two.id)
        #expect(try store.list().count == 2)
    }

    @Test("Add never overwrites: an existing file under the drawn name is refused and left as it was")
    func neverOverwrites() throws {
        let directory = Self.directory()
        defer { Self.cleanUp(directory) }
        let fixed = UUID()
        let store = DirectoryBackupStore(directory: directory, makeUUID: { fixed })
        let date = Date(timeIntervalSince1970: 4_000)
        let kept = try store.add(Data([1]), created: date)
        #expect(throws: VaultStorageError.self) { try store.add(Data([2]), created: date) }
        #expect(try store.contents(of: kept) == Data([1]))
        #expect(try store.list() == [kept])
    }

    @Test("Only names the store writes resolve: nothing outside the folder is read or removed")
    func confinedToFolder() throws {
        let directory = Self.directory()
        defer { Self.cleanUp(directory) }
        let store = DirectoryBackupStore(directory: directory)
        let first = try store.add(Data([1]), created: Date(timeIntervalSince1970: 1))
        try Data([9]).write(to: directory.appending(path: "notes.txt"))
        let ids = ["../\(directory.lastPathComponent)/notes.txt", "notes.txt", "backup-1-../x.kdbx", "backup--1-\(UUID().uuidString).kdbx"]
        for id in ids {
            let outside = VaultBackup(id: id, created: first.created, size: 1)
            #expect(throws: VaultStorageError.notFound) { try store.contents(of: outside) }
            #expect(throws: VaultStorageError.notFound) { try store.remove(outside) }
        }
        #expect(FileManager.default.fileExists(atPath: directory.appending(path: "notes.txt").path(percentEncoded: false)))
    }

    @Test("A missing folder lists as empty; a file where the folder should be is an error, not an empty list")
    func folderStates() throws {
        let directory = Self.directory()
        defer { Self.cleanUp(directory) }
        #expect(try DirectoryBackupStore(directory: directory).list().isEmpty)
        try FileManager.default.createDirectory(at: directory.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data([1]).write(to: directory)
        #expect(throws: VaultStorageError.self) { try DirectoryBackupStore(directory: directory).list() }
        #expect(throws: VaultStorageError.self) { try DirectoryBackupStore(directory: directory).add(Data([1]), created: Date()) }
    }

    @Test("The writer with the folder store: a save backs up the previous file there")
    func withWriter() throws {
        let directory = Self.directory()
        defer { Self.cleanUp(directory) }
        let vault = try VaultWriterTests.Opened()
        let store = DirectoryBackupStore(directory: directory)
        let writer = VaultWriter(file: vault.file, backups: store, retention: BackupRetention(), now: { Date(timeIntervalSince1970: 9) })
        let result = try writer.save(vault.edited, key: vault.key, options: .tests(), expected: vault.expected)
        #expect(try store.list() == [result.backup])
        #expect(try store.contents(of: result.backup) == vault.original)
    }
}
