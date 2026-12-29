// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit
import Testing
@testable import Kadbix

/// #276 (docs/DECISIONS.md storage.backups_follow_row): Kadbix's own backups of a vault go with its row, after a warning, and
/// follow it when two rows become one. Nothing else is ever deleted.
@MainActor
@Suite("Backups of a vault that leaves the list", .timeLimit(.minutes(1)))
struct BackupsWithRowTests {
    /// Two vaults in the list, with two and one backups.
    @MainActor
    struct Fixture {
        let sandbox: VaultsModelTests.Sandbox
        let root: URL
        let vaults: VaultsModel
        let first: VaultRecord.ID
        let second: VaultRecord.ID

        init() throws {
            sandbox = try VaultsModelTests.Sandbox()
            root = sandbox.folder.appending(path: "Backups")
            vaults = VaultsModel(store: sandbox.store, biometricStore: BiometricUnlockTests.FakeStore())
            first = try vaults.recordOpened(try sandbox.file("A.kdbx"))
            second = try vaults.recordOpened(try sandbox.file("B.kdbx"))
            for (id, texts) in [(first, ["a1", "a2"]), (second, ["b1"])] {
                let store = try VaultBackupFolder.store(for: id, in: root)
                for text in texts { _ = try store.add(Data(text.utf8), created: .now) }
            }
            vaults.backups = root
        }

        func contents(_ id: VaultRecord.ID) throws -> Set<String> {
            let store = DirectoryBackupStore(directory: root.appending(path: id.uuidString))
            return Set(try store.list().map { try #require(String(bytes: try store.contents(of: $0), encoding: .utf8)) })
        }

        func hasFolder(_ id: VaultRecord.ID) -> Bool {
            FileManager.default.fileExists(atPath: root.appending(path: id.uuidString).path(percentEncoded: false))
        }

        /// The next launch, on the saved list.
        func relaunched() async -> VaultsModel {
            let next = VaultsModel(store: sandbox.store, biometricStore: BiometricUnlockTests.FakeStore())
            next.backups = root
            await next.tidying?.value
            return next
        }

        /// Nothing can be deleted or moved in the folder while `body` runs.
        func locked(_ body: () async throws -> Void) async throws {
            func set(_ mode: Int) throws {
                for url in [root.appending(path: first.uuidString), root] {
                    try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path(percentEncoded: false))
                }
            }
            try set(0o500)
            defer { try? set(0o700) }
            try await body()
        }
    }

    @Test("Asked first, with how many there are; nothing is deleted before the answer")
    func asked() async throws {
        let fixture = try Fixture()
        #expect(!fixture.vaults.canRemoveAtOnce(fixture.first))
        #expect(fixture.vaults.removal == VaultRemoval(id: fixture.first, name: "A.kdbx", backups: 2, isFileMissing: false))
        await fixture.vaults.tidying?.value
        #expect(try fixture.contents(fixture.first) == ["a1", "a2"])
        #expect(fixture.vaults.library.records.count == 2)
    }

    @Test("No backup, or none left: the row goes at once, as before")
    func noBackup() throws {
        let fixture = try Fixture()
        try FileManager.default.removeItem(at: fixture.root.appending(path: fixture.first.uuidString))
        #expect(fixture.vaults.canRemoveAtOnce(fixture.first))
        #expect(fixture.vaults.removal == nil)
        _ = try VaultBackupFolder.store(for: fixture.first, in: fixture.root)
        #expect(fixture.vaults.canRemoveAtOnce(fixture.first), "an empty folder")
    }

    @Test("The vault's file is gone: the question says it, for its backups may be all that is left")
    func missingFile() async throws {
        let fixture = try Fixture()
        try FileManager.default.removeItem(at: fixture.sandbox.folder.appending(path: "A.kdbx"))
        await fixture.vaults.check(fixture.first)
        try #require(fixture.vaults.reachability[fixture.first] == .unreachable(.notFound))
        #expect(!fixture.vaults.canRemoveAtOnce(fixture.first))
        #expect(fixture.vaults.removal?.isFileMissing == true)
    }

    @Test("Removed: its backups go, not the other vault's, nor the vault's own file")
    func removed() async throws {
        let fixture = try Fixture()
        fixture.vaults.remove(fixture.first)
        await fixture.vaults.tidying?.value
        #expect(!fixture.hasFolder(fixture.first))
        #expect(try fixture.contents(fixture.second) == ["b1"])
        #expect(FileManager.default.fileExists(atPath: fixture.sandbox.folder.appending(path: "A.kdbx").path(percentEncoded: false)))
        #expect(fixture.vaults.library.backupChores.isEmpty)
    }

    @Test("They cannot be deleted now: the row goes all the same, and the next launch deletes them")
    func deletionFails() async throws {
        let fixture = try Fixture()
        try await fixture.locked { () async throws in
            fixture.vaults.remove(fixture.first)
            await fixture.vaults.tidying?.value
            #expect(fixture.vaults.library.records.map(\.id) == [fixture.second])
            #expect(fixture.vaults.library.backupChores == [BackupChore(from: fixture.first, into: nil)])
            #expect(try fixture.contents(fixture.first) == ["a1", "a2"])
        }
        let next = await fixture.relaunched()
        #expect(!fixture.hasFolder(fixture.first) && next.library.backupChores.isEmpty)
        #expect(try fixture.contents(fixture.second) == ["b1"])
    }

    @Test("Two rows become one: the row that stays has the backups of both", arguments: [false, true])
    func merged(failsFirst: Bool) async throws {
        let fixture = try Fixture()
        // "Locate…" on B points it at the file of A.
        let merge = { _ = try fixture.vaults.recordOpened(fixture.sandbox.folder.appending(path: "A.kdbx"), row: fixture.second) }
        if failsFirst {
            try await fixture.locked { () async throws in
                try merge()
                await fixture.vaults.tidying?.value
                #expect(fixture.vaults.library.backupChores == [BackupChore(from: fixture.first, into: fixture.second)])
            }
            _ = await fixture.relaunched()
        } else {
            try merge()
            await fixture.vaults.tidying?.value
        }
        #expect(fixture.vaults.library.records.map(\.id) == [fixture.second])
        #expect(try fixture.contents(fixture.second) == ["a1", "a2", "b1"])
        #expect(!fixture.hasFolder(fixture.first))
    }

    @Test("Merged, then the row that stayed is removed before the move was done: nothing is left behind")
    func mergedThenRemoved() async throws {
        let fixture = try Fixture()
        try await fixture.locked { () async throws in
            try fixture.vaults.recordOpened(fixture.sandbox.folder.appending(path: "A.kdbx"), row: fixture.second)
            await fixture.vaults.tidying?.value
            fixture.vaults.remove(fixture.second)
            await fixture.vaults.tidying?.value
        }
        let next = await fixture.relaunched()
        #expect(!fixture.hasFolder(fixture.first) && !fixture.hasFolder(fixture.second) && next.library.backupChores.isEmpty)
    }

    /// Two rows merged, and the first one's backups are still to be moved.
    static func pendingMove() async throws -> Fixture {
        let fixture = try Fixture()
        try await fixture.locked { () async throws in
            try fixture.vaults.recordOpened(fixture.sandbox.folder.appending(path: "A.kdbx"), row: fixture.second)
            await fixture.vaults.tidying?.value
        }
        return fixture
    }

    @Test("Backups on their way to a row are its own: the question is asked for them, and counts them")
    func countedOnTheirWay() async throws {
        let fixture = try await Self.pendingMove()
        #expect(!fixture.vaults.canRemoveAtOnce(fixture.second))
        #expect(fixture.vaults.removal?.backups == 3)
        try FileManager.default.removeItem(at: fixture.root.appending(path: fixture.second.uuidString))
        #expect(!fixture.vaults.canRemoveAtOnce(fixture.second), "none of its own yet")
        #expect(fixture.vaults.removal?.backups == 2)
    }

    @Test("Their row is lost from a damaged list while they are on their way: they stay, for nobody asked to delete them")
    func damagedList() async throws {
        let fixture = try await Self.pendingMove()
        var saved = fixture.vaults.library
        saved.records = []
        try fixture.sandbox.store.save(saved)
        let next = await fixture.relaunched()
        #expect(try fixture.contents(fixture.first) == ["a1", "a2"])
        #expect(next.library.backupChores == [BackupChore(from: fixture.first, into: fixture.second)], "moved if the row comes back")
    }

    @Test("A save that waits in the queue ends before anything is deleted")
    func afterSaves() async throws {
        let fixture = try Fixture()
        let (began, gate) = (TestEvent(), DispatchSemaphore(value: 0))
        Task { await VaultSaveQueue.afterSaves { began.signal(); gate.wait() } }
        #expect(await began.wait())
        fixture.vaults.remove(fixture.first)
        for _ in 0..<50 { await Task.yield() }
        try await Task.sleep(for: .milliseconds(50))
        #expect(fixture.hasFolder(fixture.first))
        gate.signal()
        await fixture.vaults.tidying?.value
        #expect(!fixture.hasFolder(fixture.first))
    }

    @Test("A save that ends after its row left has made a folder again: it goes where the row's backups went", arguments: [false, true])
    func lateSave(isMerged: Bool) async throws {
        let fixture = try Fixture()
        if isMerged {
            try fixture.vaults.recordOpened(fixture.sandbox.folder.appending(path: "A.kdbx"), row: fixture.second)
        } else {
            fixture.vaults.remove(fixture.first)
        }
        await fixture.vaults.tidying?.value
        for id in [fixture.first, UUID()] {
            _ = try VaultBackupFolder.store(for: id, in: fixture.root).add(Data("late".utf8), created: .now)
            fixture.vaults.saveEnded(id)
            await fixture.vaults.tidying?.value
            #expect(fixture.hasFolder(id) == (id != fixture.first), "only a row that left by the user's doing")
        }
        fixture.vaults.saveEnded(fixture.second)
        await fixture.vaults.tidying?.value
        #expect(try fixture.contents(fixture.second) == (isMerged ? ["a1", "a2", "b1", "late"] : ["b1"]))
    }

    @Test("The same, once its row was merged twice, or merged and then removed: it goes where the last one went", arguments: [false, true])
    func lateSaveFurther(isRemoved: Bool) async throws {
        let fixture = try Fixture()
        let file = fixture.sandbox.folder.appending(path: "A.kdbx")
        try fixture.vaults.recordOpened(file, row: fixture.second)
        let third = try fixture.vaults.recordOpened(try fixture.sandbox.file("C.kdbx"))
        if isRemoved { fixture.vaults.remove(fixture.second) } else { try fixture.vaults.recordOpened(file, row: third) }
        await fixture.vaults.tidying?.value
        _ = try VaultBackupFolder.store(for: fixture.first, in: fixture.root).add(Data("late".utf8), created: .now)
        fixture.vaults.saveEnded(fixture.first)
        await fixture.vaults.tidying?.value
        #expect(!fixture.hasFolder(fixture.first) && !fixture.hasFolder(fixture.second))
        #expect(try fixture.contents(third) == (isRemoved ? [] : ["a1", "a2", "b1", "late"]))
        #expect(fixture.vaults.library.backupChores.isEmpty)
    }

    @Test("While the saved list cannot be read, nothing is deleted or moved; then what was asked is done")
    func unreadableList() async throws {
        let fixture = try Fixture()
        let file = fixture.sandbox.store.file.path(percentEncoded: false)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file)
        let next = VaultsModel(store: fixture.sandbox.store, biometricStore: BiometricUnlockTests.FakeStore())
        next.backups = fixture.root
        try #require(!next.canSave)
        // The same file opened again, and another one opened then removed.
        let again = try next.recordOpened(fixture.sandbox.folder.appending(path: "B.kdbx"))
        let other = try next.recordOpened(try fixture.sandbox.file("C.kdbx"))
        for id in [again, other] {
            _ = try VaultBackupFolder.store(for: id, in: fixture.root).add(Data("new".utf8), created: .now)
        }
        next.remove(other)
        await next.tidying?.value
        #expect(fixture.hasFolder(other), "the row could still come back with the saved list")
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file)
        next.setSort(.name)
        await next.tidying?.value
        #expect(!fixture.hasFolder(other) && !fixture.hasFolder(again))
        #expect(try fixture.contents(fixture.second) == ["b1", "new"])
        #expect(try fixture.contents(fixture.first) == ["a1", "a2"])
    }

    @Test("A folder without a row is never deleted: the list can be lost, and its backups are then all that is left")
    func unknownFolder() async throws {
        let fixture = try Fixture()
        try FileManager.default.removeItem(at: fixture.sandbox.store.file)
        let next = await fixture.relaunched()
        #expect(next.library.records.isEmpty)
        #expect(try fixture.contents(fixture.first) == ["a1", "a2"])
        #expect(try fixture.contents(fixture.second) == ["b1"])
    }

    @Test("A chore about a row that is in the list again deletes nothing")
    func rowIsBack() async throws {
        let fixture = try Fixture()
        var saved = fixture.vaults.library
        saved.backupChores = [BackupChore(from: fixture.first, into: nil)]
        try fixture.sandbox.store.save(saved)
        let next = await fixture.relaunched()
        #expect(try fixture.contents(fixture.first) == ["a1", "a2"])
        #expect(next.library.backupChores.isEmpty)
    }
}
