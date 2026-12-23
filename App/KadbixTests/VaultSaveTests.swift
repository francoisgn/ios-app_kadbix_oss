// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit
import Testing
@testable import Kadbix

/// LOT-041 part 2 (#40): the whole write protocol on an open vault's file, with the app's adapters. Real files,
/// coordinators and presenters; synthetic fixtures.
@MainActor
@Suite("Vault save", .timeLimit(.minutes(2)))
struct VaultSaveTests {
    /// Saves as part 3 will: on a Dispatch queue, with what the model recorded.
    static func save(
        _ model: UnlockModel, at url: URL, backups root: URL, vault: UUID, expected: VaultFingerprint? = nil
    ) async throws -> Result<VaultWriteResult, VaultWriteError> {
        let database = try #require(model.database)
        let saving = try #require(model.saving)
        let presenter = try #require(model.presenter)
        let result = await onQueue {
            write(database, saving, to: CoordinatedVaultFile(url: url, presenter: presenter), backups: (root, vault),
                  expected: expected ?? saving.fingerprint)
        }
        return try #require(result)
    }

    nonisolated private static func write(
        _ database: Database, _ saving: VaultSaveContext, to file: any KDBXKit.VaultFile,
        backups: (root: URL, vault: UUID), expected: VaultFingerprint
    ) -> Result<VaultWriteResult, VaultWriteError> {
        Result { () throws(VaultWriteError) in
            let store: DirectoryBackupStore
            do throws(VaultStorageError) {
                store = try VaultBackupFolder.store(for: backups.vault, in: backups.root)
            } catch {
                throw .backup(error)
            }
            return try VaultWriter(file: file, backups: store)
                .save(database, key: saving.key, options: saving.saveOptions, expected: expected)
        }
    }

    /// Runs blocking `work` on a Dispatch queue; nil when it never ends.
    private static func onQueue<Value: Sendable>(_ work: @escaping @Sendable () -> Value) async -> Value? {
        await VaultProbe.withTimeout(.seconds(90), fallback: nil) { work() }
    }

    @Test("A save over a file that has grown above the limit does not load it and writes nothing (#282)")
    func fileAboveTheLimit() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let url = try VaultOpenTests.vault(sandbox)
        let backups = sandbox.folder.appending(path: "Backups")
        let vault = UUID()
        let model = try await VaultOpenTests.opened(url)
        try VaultOpenTests.growAboveTheLimit(url)
        let before = try FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false))
        let result = try await Self.save(model, at: url, backups: backups, vault: vault)
        #expect(result.failureValue == .currentFileUnreadable(.failed("too large")))
        let after = try FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false))
        #expect(after[.systemFileNumber] as? Int == before[.systemFileNumber] as? Int, "the same file, not replaced")
        #expect(after[.modificationDate] as? Date == before[.modificationDate] as? Date)
        #expect(after[.size] as? Int == (512 << 20) + 1)
        #expect(try VaultBackupFolder.store(for: vault, in: backups).list().isEmpty)
    }

    @Test("Open, edit, save twice, open again: the edit is in the file, the previous files are in the backups")
    func saveRoundTrip() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let url = try VaultOpenTests.vault(sandbox)
        let backups = sandbox.folder.appending(path: "Backups")
        let vault = UUID()
        let original = try Data(contentsOf: url)
        let model = try await VaultOpenTests.opened(url)
        let root = try #require(model.database?.root.uuid)
        var group = try #require(model.group(root))
        group.name = "Saved once"
        try model.update(group)
        let first = try await Self.save(model, at: url, backups: backups, vault: vault).get()
        let saved = try Data(contentsOf: url)
        #expect(saved != original)
        group.name = "Saved twice"
        try model.update(group)
        let second = try await Self.save(
            model, at: url, backups: backups, vault: vault, expected: first.fingerprint).get()
        let store = try VaultBackupFolder.store(for: vault, in: backups)
        #expect(try store.contents(of: first.backup) == original)
        #expect(try store.contents(of: second.backup) == saved)
        // Our own two saves are not another program's.
        try await Task.sleep(for: .seconds(StorageTests.pause))
        #expect(!model.fileChangedElsewhere)
        let reopened = try await VaultOpenTests.opened(url)
        #expect(reopened.database?.root.name == "Saved twice")
        #expect(reopened.saving?.fingerprint.sameContents(as: second.fingerprint) == true)
    }

    @Test("The file changed elsewhere since it opened: the save is a conflict, that file and the backups are untouched")
    func conflict() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let url = try VaultOpenTests.vault(sandbox)
        let root = sandbox.folder.appending(path: "Backups")
        let vault = UUID()
        let model = try await VaultOpenTests.opened(url)
        let theirs = Data("saved by another device".utf8)
        try theirs.write(to: url, options: .atomic)
        let result = try await Self.save(model, at: url, backups: root, vault: vault)
        guard case .conflict(let found)? = result.failureValue else {
            Issue.record("no conflict: \(result)")
            return
        }
        #expect(found.size == theirs.count)
        #expect(try Data(contentsOf: url) == theirs)
        #expect(try VaultBackupFolder.store(for: vault, in: root).list().isEmpty)
    }

    @Test("Another program saves its pending changes as our save asks for the file: a conflict, never overwritten")
    func conflictWithPendingChanges() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let url = try VaultOpenTests.vault(sandbox)
        let root = sandbox.folder.appending(path: "Backups")
        let vault = UUID()
        let model = try await VaultOpenTests.opened(url)
        let theirs = Data("typed in another program, not saved yet".utf8)
        let editing = EditingPresenter(url, changes: theirs)
        defer { editing.remove() }
        let result = try await Self.save(model, at: url, backups: root, vault: vault)
        #expect(editing.log.events == ["asked to save"])
        #expect(result.failureValue == .conflict(found: VaultFingerprint(try VaultFileSnapshot(coordinated: url))))
        #expect(try Data(contentsOf: url) == theirs)
        #expect(try VaultBackupFolder.store(for: vault, in: root).list().isEmpty)
    }

    @Test("Two saves of the open vault at once: one lands, the other is a conflict; neither says it saved what is not there")
    func twoSavesAtOnce() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let url = try VaultOpenTests.vault(sandbox)
        let backups = sandbox.folder.appending(path: "Backups")
        let vault = UUID()
        let model = try await VaultOpenTests.opened(url)
        let saving = try #require(model.saving)
        let presenter = try #require(model.presenter)
        let root = try #require(model.database?.root.uuid)
        func edited(_ name: String) throws -> Database {
            var group = try #require(model.group(root))
            group.name = name
            try model.update(group)
            return try #require(model.database)
        }
        let (first, second) = (try edited("First"), try edited("Second"))

        // The worst interleaving (review round 1 of #277): both compare, the first replaces, the second replaces and
        // reads back, the first reads back. A second save that is made to wait counts as arrived at each point.
        let compared = Meeting("the first save compared")
        let secondCompared = Meeting("the second save compared, or waits")
        let replaced = Meeting("the first save replaced")
        let secondEnded = Meeting("the second save ended, or waits")
        let exclusion = SaveExclusion(onWait: { secondCompared.signal(); secondEnded.signal() })
        @Sendable func file() -> CoordinatedVaultFile {
            CoordinatedVaultFile(url: url, presenter: presenter, exclusion: exclusion)
        }
        async let firstResult = Self.onQueue {
            let stepped = SteppedVaultFile(
                file(), afterCompare: { compared.signal(); secondCompared.wait() },
                afterReplace: { replaced.signal(); secondEnded.wait() })
            return Self.write(first, saving, to: stepped, backups: (backups, vault), expected: saving.fingerprint)
        }
        async let secondResult = Self.onQueue {
            defer { secondEnded.signal() }
            let stepped = SteppedVaultFile(
                file(), beforeAccess: { compared.wait() }, afterCompare: { secondCompared.signal(); replaced.wait() })
            return Self.write(second, saving, to: stepped, backups: (backups, vault), expected: saving.fingerprint)
        }
        let (one, two) = (try #require(await firstResult), try #require(await secondResult))
        let now = VaultFingerprint(try VaultFileSnapshot(coordinated: url))
        for result in [one, two] {
            if case .success(let saved) = result {
                #expect(saved.fingerprint.sameContents(as: now), "a save that succeeded is in the file")
            }
        }
        #expect((try? one.get()) != nil)
        #expect(two.failureValue == .conflict(found: now))
        #expect(try await VaultOpenTests.opened(url).database?.root.name == "First")
    }
}
