// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import KDBXKit

/// The write protocol of ADR 0004 (LOT-041 part 1): serialise and verify, compare with the file as opened, back up,
/// replace, read back; the original file untouched on every failure.
struct VaultWriterTests {
    /// A vault as the app holds it after opening: the file's bytes, the model read from them and the fingerprint.
    struct Opened {
        let key: CompositeKey
        let original: Data
        let file: MemoryVaultFile
        let backups = MemoryBackupStore()
        let expected: VaultFingerprint
        /// The model with one entry added, the edit to save.
        let edited: Database

        init() throws {
            key = try KDBXSaveTests.key()
            original = try KDBXDatabase.save(KDBXSaveTests.database(), key: key)
            file = MemoryVaultFile(contents: original)
            expected = file.fingerprint
            var database = try KDBXDatabase.open(original, key: key)
            database.root.entries.append(KDBXSaveTests.entry("three"))
            edited = database
        }

        func writer(retention: BackupRetention = .init(maximumCount: 10), now: Date = Date(timeIntervalSince1970: 5_000))
            -> VaultWriter {
            VaultWriter(file: file, backups: backups, retention: retention, now: { now })
        }

        func save(_ database: Database? = nil, options: KDBXSaveOptions = .init()) throws(VaultWriteError) -> VaultWriteResult {
            try writer().save(database ?? edited, key: key, options: options, expected: expected)
        }

        /// The file holds the bytes it was opened from, and nothing was backed up unless `backedUp`.
        func expectUntouched(backedUp: Bool = false, sourceLocation: SourceLocation = #_sourceLocation) {
            #expect(file.contents == original, sourceLocation: sourceLocation)
            #expect(backups.items.map(\.contents) == (backedUp ? [original] : []), sourceLocation: sourceLocation)
        }
    }

    @Test("Happy path: the steps in order, inside one exclusive access; the file opens with the same key to the edit")
    func happyPath() throws {
        let vault = try Opened()
        let result = try vault.save()
        #expect(vault.file.log == ["begin", "read", "replace", "read", "end"])
        let reopened = try KDBXDatabase.open(vault.file.contents, key: vault.key)
        #expect(ModelDump.text(reopened) == ModelDump.text(vault.edited))
        #expect(vault.file.contents != vault.original)
        // Credentials unchanged: the same key opens it, another does not.
        #expect(throws: KDBXError.wrongKeyOrCorrupted) {
            try KDBXDatabase.open(vault.file.contents, key: CompositeKey(password: "other", keyFile: nil))
        }
        // The previous file is the backup; the new fingerprint is the file's as it now stands.
        #expect(vault.backups.items.map(\.contents) == [vault.original])
        #expect(result.backup == vault.backups.items.first?.backup)
        #expect(result.backup.created == Date(timeIntervalSince1970: 5_000))
        #expect(result.backup.size == vault.original.count)
        #expect(result.fingerprint == vault.file.fingerprint)
        #expect(result.expiredBackups.isEmpty)
        #expect(result.retentionFailure == nil)
    }

    @Test("Two saves in a row: the second compares with the fingerprint the first returned")
    func consecutiveSaves() throws {
        let vault = try Opened()
        let first = try vault.save()
        var database = vault.edited
        database.root.entries.append(KDBXSaveTests.entry("four"))
        _ = try vault.writer().save(database, key: vault.key, expected: first.fingerprint)
        #expect(try KDBXDatabase.open(vault.file.contents, key: vault.key).root.entries.count == 4)
        #expect(vault.backups.items.count == 2)
        // The first fingerprint no longer matches: a third save from it is a conflict.
        #expect(throws: VaultWriteError.conflict(found: vault.file.fingerprint)) {
            try vault.writer().save(database, key: vault.key, expected: first.fingerprint)
        }
    }

    @Test("(a) Serialisation refused: nothing is read, backed up or written")
    func serialisationFailure() throws {
        let vault = try Opened()
        var database = vault.edited
        database.saveSettings = nil
        #expect(throws: VaultWriteError.serialization(.noSettings)) { try vault.save(database) }
        #expect(vault.file.log.isEmpty)
        vault.expectUntouched()
    }

    @Test("(b) In-memory verification refused (read-back limits of the options it was opened with): nothing written")
    func verificationFailure() throws {
        let vault = try Opened()
        let options = KDBXSaveOptions(readBack: KDBXOpenOptions(maximumXMLElements: 10))
        #expect(throws: VaultWriteError.serialization(.verification(.xml(.elementLimitExceeded(path: "KeePassFile/Root/Group/Name"))))) {
            try vault.save(options: options)
        }
        #expect(vault.file.log.isEmpty)
        vault.expectUntouched()
    }

    @Test("(c) The file changed since it was opened: a typed conflict, never overwritten, nothing backed up")
    func conflict() throws {
        let vault = try Opened()
        let theirs = try KDBXDatabase.save(KDBXSaveTests.database(), key: vault.key)
        vault.file.contents = theirs
        #expect(throws: VaultWriteError.conflict(found: vault.file.fingerprint)) { try vault.save() }
        #expect(vault.file.contents == theirs)
        #expect(vault.backups.items.isEmpty)
        #expect(!vault.file.log.contains("replace"))
    }

    @Test("(c) Same size, one byte changed, same modification date: a conflict (the bytes decide)")
    func sameSizeOtherBytes() throws {
        let vault = try Opened()
        vault.file.contents[vault.file.contents.count - 1] ^= 1
        let theirs = vault.file.contents
        #expect(throws: VaultWriteError.conflict(found: vault.file.fingerprint)) { try vault.save() }
        #expect(vault.file.contents == theirs)
    }

    @Test("(c) Same bytes, another modification date (a provider touched it): not a conflict")
    func touchedNotChanged() throws {
        let vault = try Opened()
        vault.file.modificationDate += 3_600
        _ = try vault.save()
        #expect(vault.backups.items.map(\.contents) == [vault.original])
    }

    @Test("(c) The file cannot be read before the save, or the exclusive access is refused: nothing written")
    func currentUnreadable() throws {
        let vault = try Opened()
        vault.file.readFailures = [0: .unavailable]
        #expect(throws: VaultWriteError.currentFileUnreadable(.unavailable)) { try vault.save() }
        vault.expectUntouched()
        vault.file.readFailures = [:]
        vault.file.accessFailure = .notPermitted
        #expect(throws: VaultWriteError.access(.notPermitted)) { try vault.save() }
        vault.expectUntouched()
    }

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

    @Test("(e) The replace fails (disk full, provider refusing): the file as it was, the backup kept",
          arguments: [VaultStorageError.noSpace, .notPermitted, .failed("NSCocoaErrorDomain 512")])
    func replaceFailure(error: VaultStorageError) throws {
        let vault = try Opened()
        vault.file.replaceFailure = error
        #expect(throws: VaultWriteError.replace(error)) { try vault.save() }
        vault.expectUntouched(backedUp: true)
    }

    @Test("(f) The provider dropped the write: a mismatch, the previous file intact")
    func droppedWrite() throws {
        let vault = try Opened()
        vault.file.writeBehaviour = .drops
        #expect(throws: VaultWriteError.readBack(.mismatch(previousIntact: true))) { try vault.save() }
        vault.expectUntouched(backedUp: true)
        #expect(vault.file.log == ["begin", "read", "replace", "read", "end"])
    }

    @Test("(f) Other bytes landed: the previous file is put back and read back")
    func corruptedWriteRestored() throws {
        let vault = try Opened()
        vault.file.writeBehaviour = .corruptsOnce
        #expect(throws: VaultWriteError.readBack(.mismatch(previousIntact: true))) { try vault.save() }
        vault.expectUntouched(backedUp: true)
        #expect(vault.file.log == ["begin", "read", "replace", "read", "replace", "read", "end"])
    }

    @Test("(f) Other bytes landed and the restore failed too: said so; the backup holds the previous file")
    func corruptedWriteNotRestored() throws {
        let vault = try Opened()
        vault.file.writeBehaviour = .corrupts
        #expect(throws: VaultWriteError.readBack(.mismatch(previousIntact: false))) { try vault.save() }
        #expect(vault.file.contents != vault.original)
        #expect(vault.backups.items.map(\.contents) == [vault.original])
    }

    @Test("(f) The read-back itself fails: typed; the backup holds the previous file")
    func readBackUnreadable() throws {
        let vault = try Opened()
        vault.file.readFailures = [1: .unavailable]
        #expect(throws: VaultWriteError.readBack(.unreadable(.unavailable))) { try vault.save() }
        #expect(vault.backups.items.map(\.contents) == [vault.original])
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
    }
}
