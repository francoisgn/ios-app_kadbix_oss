// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import KDBXKit

/// Step (d) of the write protocol and the retention (ADR 0004 "keep a local backup of the previous file";
/// docs/DECISIONS.md `storage.backup_retention`): a failure at the backup leaves the file untouched, failed saves never
/// push distinct older versions out, and the retention runs only after a save that landed.
struct VaultWriterBackupTests {
    typealias Opened = VaultWriterTests.Opened

    @Test("(d) The backup fails (disk full): nothing written", arguments: [VaultStorageError.noSpace, .notPermitted])
    func backupFailure(error: VaultStorageError) throws {
        let vault = try Opened()
        vault.backups.addFailure = error
        #expect(throws: VaultWriteError.backup(error)) { try vault.save() }
        #expect(!vault.file.log.contains("replace"))
        vault.expectUntouched()
    }

    @Test("(d) The backup does not read back as the previous file: nothing written")
    func backupNotVerified() throws {
        let vault = try Opened()
        vault.backups.garblesContents = true
        #expect(throws: VaultWriteError.backupNotVerified) { try vault.save() }
        #expect(!vault.file.log.contains("replace"))
        #expect(vault.file.contents == vault.original)
    }

    @Test("(d) The newest backup has the file's size but one byte differs: not reused, a new backup holds the file")
    func sameSizeBackupNotReused() throws {
        let vault = try Opened()
        var near = vault.original
        near[near.count - 1] ^= 1
        _ = try vault.backups.add(near, created: Date(timeIntervalSince1970: 1))
        let result = try vault.save()
        #expect(vault.backups.items.map(\.contents) == [near, vault.original])
        #expect(result.backup == vault.backups.items.last?.backup)
    }

    @Test("(d) The newest backup cannot be read to compare: treated as not reusable, a new backup is added")
    func unreadableNewestBackup() throws {
        let vault = try Opened()
        let other = try vault.backups.add(Data(vault.original.reversed()), created: Date(timeIntervalSince1970: 1))
        vault.backups.contentsFailure = { $0.id == other.id ? .unavailable : nil }
        let result = try vault.save()
        #expect(vault.backups.items.map(\.contents) == [Data(vault.original.reversed()), vault.original])
        #expect(result.backup != other)
    }

    @Test("(d) A new backup that does not read back is removed: failed saves cannot push older versions out")
    func unverifiedBackupsRemoved() throws {
        let vault = try Opened()
        let older = [Data([1]), Data([2])]
        for (index, bytes) in older.enumerated() { _ = try vault.backups.add(bytes, created: Date(timeIntervalSince1970: Double(index))) }
        let retention = BackupRetention(maximumCount: 3)
        vault.backups.garblesContents = true
        for _ in 0..<3 {
            #expect(throws: VaultWriteError.backupNotVerified) {
                try vault.writer(retention: retention).save(vault.edited, key: vault.key, expected: vault.expected)
            }
        }
        #expect(vault.backups.items.map(\.contents) == older)
        // The read-back throws instead: the new backup is removed too, and the save stops on the storage error.
        vault.backups.garblesContents = false
        vault.backups.contentsFailure = { $0.created == Date(timeIntervalSince1970: 5_000) ? .unavailable : nil }
        #expect(throws: VaultWriteError.backup(.unavailable)) {
            try vault.writer(retention: retention).save(vault.edited, key: vault.key, expected: vault.expected)
        }
        #expect(vault.backups.items.map(\.contents) == older)
        vault.backups.contentsFailure = { _ in nil }
        _ = try vault.writer(retention: retention).save(vault.edited, key: vault.key, expected: vault.expected)
        #expect(vault.backups.items.map(\.contents) == older + [vault.original])
        #expect(vault.file.contents != vault.original)
    }

    @Test("(d) Listing the backups fails: nothing written", arguments: [VaultStorageError.unavailable])
    func backupListFailure(error: VaultStorageError) throws {
        let vault = try Opened()
        vault.backups.listFailure = error
        #expect(throws: VaultWriteError.backup(error)) { try vault.save() }
        vault.expectUntouched()
    }

    @Test("(d) Repeated failed saves add one backup of the same file, so a success keeps the distinct older versions")
    func repeatedFailures() throws {
        let vault = try Opened()
        let older = [Data([1]), Data([2])]
        for (index, bytes) in older.enumerated() { _ = try vault.backups.add(bytes, created: Date(timeIntervalSince1970: Double(index))) }
        vault.file.replaceFailure = .notPermitted
        for _ in 0..<3 {
            #expect(throws: VaultWriteError.replace(.notPermitted)) {
                try vault.writer(retention: .init(maximumCount: 3)).save(vault.edited, key: vault.key, expected: vault.expected)
            }
        }
        #expect(vault.backups.items.map(\.contents) == older + [vault.original])
        vault.file.replaceFailure = nil
        let result = try vault.writer(retention: .init(maximumCount: 3)).save(vault.edited, key: vault.key, expected: vault.expected)
        #expect(vault.backups.items.map(\.contents) == older + [vault.original])
        #expect(vault.backups.adds == 3)
        #expect(result.backup == vault.backups.items.last?.backup)
        #expect(result.expiredBackups.isEmpty)
    }

    @Test("Retention: the oldest beyond the count are removed after the save, the new backup always kept")
    func retentionAfterSave() throws {
        let vault = try Opened()
        var fingerprint = vault.expected
        var database = vault.edited
        for second in 0..<5 {
            database.root.entries.append(KDBXSaveTests.entry("n\(second)"))
            let writer = vault.writer(retention: .init(maximumCount: 3), now: Date(timeIntervalSince1970: Double(10_000 + second)))
            let result = try writer.save(database, key: vault.key, expected: fingerprint)
            fingerprint = result.fingerprint
            #expect(result.expiredBackups.count == (second < 3 ? 0 : 1))
        }
        #expect(vault.backups.items.map(\.backup.created.timeIntervalSince1970) == [10_002, 10_003, 10_004])
    }

    @Test("Retention: the backup this save made is kept even when older backups carry later dates (clock moved back)")
    func retentionClockSkew() throws {
        let vault = try Opened()
        for second in 1...3 {
            _ = try vault.backups.add(Data([UInt8(second)]), created: Date(timeIntervalSince1970: 90_000 + Double(second)))
        }
        let result = try vault.writer(retention: .init(maximumCount: 1)).save(vault.edited, key: vault.key, expected: vault.expected)
        // The newest by date and the one just made stay.
        #expect(vault.backups.items.map(\.contents) == [Data([3]), vault.original])
        #expect(result.expiredBackups.map(\.size) == [1, 1])
    }

    @Test("Retention failure does not fail a save that landed: reported in the result")
    func retentionFailure() throws {
        let vault = try Opened()
        _ = try vault.backups.add(Data([1]), created: Date(timeIntervalSince1970: 1))
        vault.backups.removeFailure = .unavailable
        let result = try vault.writer(retention: .init(maximumCount: 1)).save(vault.edited, key: vault.key, expected: vault.expected)
        #expect(result.retentionFailure == .unavailable)
        #expect(result.expiredBackups.isEmpty)
        #expect(try KDBXDatabase.open(vault.file.contents, key: vault.key).root.entries.count == 3)
    }}
