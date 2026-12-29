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

    @Test("The chores are saved and read again; one that does not read is dropped, never taken for a deletion")
    func stored() throws {
        let (one, two) = (UUID(), UUID())
        let library = VaultLibrary(backupChores: [BackupChore(from: one, into: two), BackupChore(from: two, into: nil)])
        #expect(try VaultLibraryStore.decode(VaultLibraryStore.encode(library)) == library)
        for bad in [#"{"from":"\#(one)"}"#, #"{"from":"\#(one)","into":"\#(two)"}"#, #"{"action":"move","from":"\#(one)"}"#,
                    #"{"action":"move","from":"\#(one)","into":"?"}"#, #"{"action":"delete","from":"\#(one)","into":"\#(two)"}"#,
                    #"{"action":"delete"}"#, #"{"action":"wipe","from":"\#(one)"}"#] {
            let read = try VaultLibraryStore.decode(Data(#"{"version":1,"records":[],"backupChores":[\#(bad)]}"#.utf8))
            #expect(read.backupChores.isEmpty, "\(bad)")
        }
        #expect(try VaultLibraryStore.decode(Data(#"{"version":1,"records":[]}"#.utf8)).backupChores.isEmpty)
    }

    @Test("In the session: Remove asks, then the answer removes; the launch windows wait; unsaved changes are said first")
    func session() async throws {
        let fixture = try await PlacesModelTests.fixture()
        let (session, vaults) = (fixture.session, fixture.session.vaults)
        let row = try #require(session.unlockedRow)
        let root = try #require(vaults.backups)
        #expect(root == session.unlock.backups)
        let store = try VaultBackupFolder.store(for: row, in: root)
        defer { try? FileManager.default.removeItem(at: store.directory) }
        _ = try store.add(Data("old".utf8), created: .now)
        session.askToRemove(row)
        #expect(vaults.removal?.id == row && session.unlockedRow == row, "still open while it is asked")
        session.path = []
        #expect(session.holdsLaunchWindows)
        vaults.removal = nil
        session.remove(row)
        await vaults.tidying?.value
        #expect(session.unlockedRow == nil && vaults.library.records.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: store.directory.path(percentEncoded: false)))
    }

    @Test("What the question says: how many, or not when they cannot be counted, and the missing file")
    func message() throws {
        func said(_ backups: Int?, missing: Bool) -> [String] {
            VaultRemovalAlert.message(VaultRemoval(id: UUID(), name: "A", backups: backups, isFileMissing: missing)).map(\.key)
        }
        #expect(said(3, missing: false).count == 1 && said(3, missing: false).first?.contains("%@") == true)
        #expect(said(nil, missing: false).first?.contains("%@") == false)
        #expect(said(3, missing: true).count == 2)
    }

    @Test("The screens: Remove asks, the question's button removes, and the swipe does not take the row away by itself", arguments: [
        ("RootView", #"remove: session\.askToRemove,"#, 1),
        ("RootView", #"\.modifier\(VaultRemovalAlert\(vaults: session\.vaults, remove: session\.remove\)\)"#, 1),
        ("VaultRemovalAlert", #"Button\("Remove and Delete Backups", role: \.destructive\) \{ remove\(removal\.id\) \}"#, 1),
        ("MyVaultsView", #"Button\("Remove", [^\n]*role: \.destructive"#, 0)
    ])
    func screens(file: String, pattern: String, count: Int) throws {
        let url = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Kadbix/Views/\(file).swift")
        #expect(try String(contentsOf: url, encoding: .utf8).matches(of: try Regex(pattern)).count == count)
    }
}
