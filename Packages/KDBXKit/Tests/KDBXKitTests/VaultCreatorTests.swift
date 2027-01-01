// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import KDBXKit

/// Creating a vault (LOT-043): the file is verified in memory, put in place by someone else (the system's dialog), then
/// read back, compared and decrypted before anything is called created; what is not ours is never touched.
struct VaultCreatorTests {
    struct Created {
        let database: Database
        let key: CompositeKey
        let new: NewVaultFile
        let file: MemoryVaultFile

        /// `landed`: what the storage holds afterwards, from the bytes it was given.
        init(landed: (Data) -> Data = { $0 }) throws {
            database = try NewVaultTests.vault()
            key = try NewVaultTests.key()
            new = try VaultCreator.prepare(database, key: key, options: .tests())
            file = MemoryVaultFile(contents: landed(new.contents))
        }

        func check(key other: CompositeKey? = nil) throws(VaultCreateError) -> CreatedVault {
            try VaultCreator.check(new, in: file).open(key: other ?? key, options: .tests())
        }

        /// The error of a check that must fail.
        func failure() -> VaultCreateError? {
            do throws(VaultCreateError) {
                _ = try check()
                return nil
            } catch {
                return error
            }
        }
    }

    @Test("The file landed whole: read once inside the access, decrypted, and its fingerprint given for the first save")
    func landed() throws {
        let vault = try Created()
        let created = try vault.check()
        #expect(vault.file.log == ["begin", "read", "end"])
        #expect(ModelDump.text(created.database) == ModelDump.text(vault.database))
        #expect(created.fingerprint == vault.file.fingerprint)
        // The next save starts from it.
        var edited = created.database
        edited.root.entries.append(KDBXSaveTests.entry("first"))
        let writer = VaultWriter(file: vault.file, backups: MemoryBackupStore())
        _ = try writer.save(edited, key: vault.key, options: .tests(), expected: created.fingerprint)
    }

    @Test("Too short to be told from another file (empty, or what every vault starts with): said, never deleted", arguments: [0, 1, 12, 40])
    func tooShortToKnow(length: Int) throws {
        let vault = try Created { $0.prefix(length) }
        #expect(vault.failure() == .incomplete(removed: false))
        #expect(!vault.file.isRemoved && vault.file.log == ["begin", "read", "end"])
    }

    @Test("Cut short after its random seed, even by one byte: taken back, never called created", arguments: [200, 300, -1])
    func cutShort(length: Int) throws {
        let vault = try Created { length < 0 ? $0.dropLast() : $0.prefix(length) }
        #expect(vault.failure() == .incomplete(removed: true))
        #expect(vault.file.isRemoved)
        #expect(vault.file.log == ["begin", "read", "remove", "end"])
    }

    @Test("Cut short and the storage refuses to delete it: said")
    func cutShortKept() throws {
        let vault = try Created { $0.prefix(300) }
        vault.file.removeFailure = .notPermitted
        #expect(vault.failure() == .incomplete(removed: false))
    }

    @Test("Its own start then other bytes (padded, garbled): ours, taken back")
    func garbledTail() throws {
        let garbled = try Created { $0.prefix($0.count - 40) + Data(repeating: 0, count: 40) }
        #expect(garbled.failure() == .incomplete(removed: true))
        let padded = try Created { $0 + Data(repeating: 0, count: 512) }
        #expect(padded.failure() == .incomplete(removed: true))
    }

    @Test("Another file is there, another vault included (a write the provider dropped): not touched")
    func anotherFile() throws {
        let other = try KDBXDatabase.save(KDBXSaveTests.database(), key: KDBXSaveTests.key(), options: .tests())
        for contents in [other, Data("a text".utf8)] {
            let vault = try Created { _ in contents }
            #expect(vault.failure() == .otherContents)
            #expect(vault.file.contents == contents)
            #expect(vault.file.log == ["begin", "read", "end"])
        }
    }

    @Test("Not readable, or no access: not confirmed, and nothing is deleted")
    func unreadable() throws {
        let vault = try Created()
        vault.file.readFailures = [0: .unavailable]
        #expect(vault.failure() == .notConfirmed(.unavailable))
        #expect(vault.file.log == ["begin", "read", "end"])
        let refused = try Created()
        refused.file.accessFailure = .notPermitted
        #expect(refused.failure() == .notConfirmed(.notPermitted))
        #expect(refused.file.log.isEmpty)
    }

    @Test("The credentials must open the file that landed")
    func otherKey() throws {
        let vault = try Created()
        let other = try CompositeKey(password: "other", keyFile: nil)
        #expect(throws: VaultCreateError.doesNotOpen(.wrongKeyOrCorrupted)) { try vault.check(key: other) }
        #expect(!vault.file.isRemoved)
    }

    @Test("Refused before any file exists: a name the format cannot store, a stop during the key derivation")
    func notPrepared() throws {
        let key = try NewVaultTests.key()
        #expect(throws: VaultCreateError.self) {
            try VaultCreator.prepare(NewVaultTests.vault("\u{1}"), key: key, options: .tests())
        }
        #expect(throws: VaultCreateError.serialization(.cancelled)) {
            try VaultCreator.prepare(NewVaultTests.vault(), key: key, options: .tests(shouldCancel: { true }))
        }
    }

    @Test("Nothing of the file shows in a description")
    func descriptions() throws {
        let new = try Created().new
        #expect("\(new)" == "NewVaultFile(\(new.contents.count) bytes)")
    }
}
