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
            original = try KDBXDatabase.save(KDBXSaveTests.database(), key: key, options: .tests())
            file = MemoryVaultFile(contents: original)
            expected = file.fingerprint
            var database = try KDBXDatabase.open(original, key: key, options: .tests())
            database.root.entries.append(KDBXSaveTests.entry("three"))
            edited = database
        }

        func writer(retention: BackupRetention = .init(), now: Date = Date(timeIntervalSince1970: 5_000))
            -> VaultWriter {
            VaultWriter(file: file, backups: backups, retention: retention, now: { now })
        }

        func save(_ database: Database? = nil, options: KDBXSaveOptions = .tests()) throws(VaultWriteError) -> VaultWriteResult {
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
        let reopened = try KDBXDatabase.open(vault.file.contents, key: vault.key, options: .tests())
        #expect(ModelDump.text(reopened) == ModelDump.text(vault.edited))
        #expect(vault.file.contents != vault.original)
        // Credentials unchanged: the same key opens it, another does not.
        #expect(throws: KDBXError.wrongKeyOrCorrupted) {
            try KDBXDatabase.open(vault.file.contents, key: CompositeKey(password: "other", keyFile: nil), options: .tests())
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
        _ = try vault.writer().save(database, key: vault.key, options: .tests(), expected: first.fingerprint)
        #expect(try KDBXDatabase.open(vault.file.contents, key: vault.key, options: .tests()).root.entries.count == 4)
        #expect(vault.backups.items.count == 2)
        // The first fingerprint no longer matches: a third save from it is a conflict.
        #expect(throws: VaultWriteError.conflict(found: vault.file.fingerprint)) {
            try vault.writer().save(database, key: vault.key, options: .tests(), expected: first.fingerprint)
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
        let options = KDBXSaveOptions.tests(readBack: KDBXOpenOptions.tests(maximumXMLElements: 10))
        #expect(throws: VaultWriteError.serialization(.verification(.xml(.elementLimitExceeded(path: "KeePassFile/Root/Group/Name"))))) {
            try vault.save(options: options)
        }
        #expect(vault.file.log.isEmpty)
        vault.expectUntouched()
    }

    @Test("(b) A new file above the size limit: refused before the file is waited for or backed up; at the limit it is saved (#282)")
    func sizeLimit() throws {
        let vault = try Opened()
        // Without compression the size does not depend on the random keys: the same database always gives the same one.
        var database = vault.edited
        database.saveSettings?.compression = .none
        let size = try KDBXDatabase.save(database, key: vault.key, options: .tests()).count
        func save(limit: Int) throws(VaultWriteError) -> VaultWriteResult {
            try VaultWriter(file: vault.file, backups: vault.backups, maximumFileBytes: limit)
                .save(database, key: vault.key, options: .tests(), expected: vault.expected)
        }
        #expect(throws: VaultWriteError.replace(.tooLarge)) { try save(limit: size - 1) }
        #expect(vault.file.log.isEmpty)
        vault.expectUntouched()
        #expect(try save(limit: size).fingerprint.size == size)
        #expect(vault.file.contents.count == size)
    }

    @Test("(c) The file changed since it was opened: a typed conflict, never overwritten, nothing backed up")
    func conflict() throws {
        let vault = try Opened()
        let theirs = try KDBXDatabase.save(KDBXSaveTests.database(), key: vault.key, options: .tests())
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
        // Not untouched: the file keeps what the failed restore left, the previous bytes garbled by this provider.
        #expect(vault.file.contents == Data(vault.original.reversed()))
        #expect(vault.backups.items.map(\.contents) == [vault.original])
    }

    @Test("(f) The read-back itself fails: typed; the file holds what the replace wrote, the backup the previous file")
    func readBackUnreadable() throws {
        let vault = try Opened()
        vault.file.readFailures = [1: .unavailable]
        #expect(throws: VaultWriteError.readBack(.unreadable(.unavailable))) { try vault.save() }
        // Not untouched: the replace landed (this double stores the bytes), only reading it back failed; nothing is
        // put back blindly over a file that could not be read.
        #expect(vault.file.log == ["begin", "read", "replace", "read", "end"])
        #expect(vault.file.contents != vault.original)
        let reopened = try KDBXDatabase.open(vault.file.contents, key: vault.key, options: .tests())
        #expect(ModelDump.text(reopened) == ModelDump.text(vault.edited))
        #expect(vault.backups.items.map(\.contents) == [vault.original])
    }
}

/// Preparing the bytes, then writing them (#398).
extension VaultWriterTests {
    @Test("After a conflict the caller still has the bytes: verified, they open to the edit, and land once the file is known")
    func conflictGivesTheVerifiedBytes() throws {
        let vault = try Opened()
        let prepared = try VaultWriter.prepare(vault.edited, key: vault.key, options: .tests())
        let theirs = Data("saved by another device".utf8)
        vault.file.contents = theirs
        #expect(throws: VaultWriteError.conflict(found: vault.file.fingerprint)) {
            try vault.writer().write(prepared, expected: vault.expected)
        }
        #expect(vault.file.contents == theirs && vault.backups.items.isEmpty)
        let reopened = try KDBXDatabase.open(prepared.contents, key: vault.key, options: .tests())
        #expect(ModelDump.text(reopened) == ModelDump.text(vault.edited))
        // The same bytes, not encrypted anew.
        _ = try vault.writer().write(prepared, expected: vault.file.fingerprint)
        #expect(vault.file.contents == prepared.contents)
        #expect(vault.backups.items.map(\.contents) == [theirs])
    }

    @Test("A database that cannot be serialised is refused by prepare, which touches no file")
    func prepareRefuses() throws {
        var database = try Opened().edited
        database.saveSettings = nil
        #expect(throws: VaultWriteError.serialization(.noSettings)) {
            try VaultWriter.prepare(database, key: KDBXSaveTests.key(), options: .tests())
        }
    }

    /// Counts how often the engine asks whether to stop: the same number for the same derivation.
    private final class Polls: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        func poll() -> Bool {
            lock.withLock { count += 1 }
            return false
        }
        func take() -> Int {
            lock.withLock {
                defer { count = 0 }
                return count
            }
        }
    }

    @Test("A save derives the key as often as its encryption alone; with the bytes at hand, a write derives none")
    func oneDerivationPerSave() throws {
        let vault = try Opened()
        let polls = Polls()
        var options = KDBXSaveOptions.tests()
        options.shouldCancel = { polls.poll() }
        _ = try KDBXDatabase.save(vault.edited, key: vault.key, options: options)
        let once = polls.take()
        #expect(once > 0)
        let prepared = try VaultWriter.prepare(vault.edited, key: vault.key, options: options)
        #expect(polls.take() == once)
        let landed = try vault.writer().write(prepared, expected: vault.expected)
        #expect(polls.take() == 0)
        _ = try vault.writer().save(vault.edited, key: vault.key, options: options, expected: landed.fingerprint)
        #expect(polls.take() == once)
    }

    /// Whether bytes were freed.
    private final class Freed: @unchecked Sendable {
        private let lock = NSLock()
        private var isFreed = false
        var value: Bool {
            get { lock.withLock { isFreed } }
            set { lock.withLock { isFreed = newValue } }
        }
    }

    @Test("The bytes of a conflict go with the caller's value: neither the writer nor the error keeps them")
    func conflictBytesDropped() throws {
        let vault = try Opened()
        let writer = vault.writer()
        let freed = Freed()
        vault.file.contents = Data("saved by another device".utf8)
        var prepared: NewVaultFile? = try Self.watched(VaultWriter.prepare(vault.edited, key: vault.key, options: .tests()), freed)
        var error: VaultWriteError?
        if let prepared {
            do {
                _ = try writer.write(prepared, expected: vault.expected)
            } catch let conflict {
                error = conflict
            }
        }
        #expect(error == .conflict(found: vault.file.fingerprint))
        #expect(!freed.value && prepared != nil)
        prepared = nil
        #expect(freed.value)
        withExtendedLifetime((writer, error)) {}
    }

    /// The same bytes, in memory that says when it is freed.
    private static func watched(_ file: NewVaultFile, _ freed: Freed) throws -> NewVaultFile {
        let count = file.contents.count
        let memory = UnsafeMutableRawPointer.allocate(byteCount: count, alignment: 1)
        file.contents.withUnsafeBytes { memory.copyMemory(from: $0.baseAddress ?? UnsafeRawPointer(memory), byteCount: count) }
        return NewVaultFile(contents: Data(bytesNoCopy: memory, count: count, deallocator: .custom { memory, _ in
            memory.deallocate()
            freed.value = true
        }))
    }
}
