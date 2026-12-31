// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit
import Testing
@testable import Kadbix

/// LOT-041 part 3 (#40, #254, #279): the user saves the open vault. Real files, coordinators and presenters; synthetic
/// fixtures; the app's own queue.
@MainActor
@Suite("Save flow", .timeLimit(.minutes(3)))
struct SaveFlowTests {
    /// A vault of My Vaults, open on the app's own opener and saver.
    @MainActor
    struct Flow {
        let sandbox: VaultsModelTests.Sandbox
        let session: VaultSession
        let url: URL
        var unlock: UnlockModel { session.unlock }
        var backups: URL { sandbox.folder.appending(path: "Backups") }

        /// `link`: the vault is chosen through a symbolic link to it.
        init(link: Bool = false, keepRunning: @escaping UnlockModel.KeepRunning = UnlockModel.backgroundTask) async throws {
            sandbox = try VaultsModelTests.Sandbox()
            let file = try VaultOpenTests.vault(sandbox)
            if link {
                // A link to a link, the second one relative.
                let near = sandbox.folder.appending(path: "Near.kdbx")
                url = sandbox.folder.appending(path: "Link.kdbx")
                let files = FileManager.default
                try files.createSymbolicLink(atPath: near.path(percentEncoded: false), withDestinationPath: file.lastPathComponent)
                try files.createSymbolicLink(at: url, withDestinationURL: near)
            } else {
                url = file
            }
            session = VaultSession(
                vaults: VaultsModelTests.patient(sandbox.store),
                unlock: UnlockModel(backups: sandbox.folder.appending(path: "Backups"), keepRunning: keepRunning))
            session.picked(url)
            try await reopen()
        }

        /// Unlocks what is on screen.
        func reopen() async throws {
            unlock.password = try DatabaseOpenerTests.password()
            await VaultSessionTests.unlockAndWait(session)
            try #require(unlock.database != nil, "\(unlock.phase)")
        }

        func edit(_ name: String) throws {
            let root = try #require(unlock.database?.root.uuid)
            var group = try #require(unlock.group(root))
            group.name = name
            try unlock.update(group)
        }

        /// The name of the top group in the file at `url`.
        func stored(at url: URL) async throws -> String? {
            try await VaultOpenTests.opened(url).database?.root.name
        }

        /// Another program (the Files app) moves the file; returns its new place.
        func move(_ url: URL, to name: String = "\(UUID().uuidString)-moved.kdbx") async throws -> URL {
            let moved = sandbox.folder.appending(path: name)
            let mover = try await OtherMover(holding: url, thenMovingTo: moved)
            try #require(await mover.finish())
            return moved
        }
    }

    static func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) }

    @Test("Open, edit, save, lock, reopen: the edit is there, the previous file is in the backups; then save again")
    func endToEnd() async throws {
        let flow = try await Flow()
        let original = try Data(contentsOf: flow.url)
        try flow.edit("Saved once")
        #expect(flow.unlock.hasUnsavedChanges)
        guard case .saved = await flow.session.save() else {
            Issue.record("not saved: \(String(describing: flow.unlock.saveFailure))")
            return
        }
        #expect(!flow.unlock.hasUnsavedChanges)
        #expect(!flow.unlock.isSaving)
        #expect(flow.unlock.saveFailure == nil)
        let row = try #require(flow.session.row)
        let store = try VaultBackupFolder.store(for: row, in: flow.backups)
        #expect(try store.list().map { try store.contents(of: $0) } == [original])
        // The next save compares with the file as the first one left it.
        try flow.edit("Saved twice")
        await flow.session.save()
        #expect(!flow.unlock.hasUnsavedChanges)
        flow.unlock.lock()
        try await flow.reopen()
        #expect(flow.unlock.database?.root.name == "Saved twice")
        #expect(try store.list().count == 2)
    }

    @Test("Nothing to save: no open vault, or no edit; the file is not touched")
    func nothingToSave() async throws {
        let flow = try await Flow()
        let original = try Data(contentsOf: flow.url)
        #expect(await flow.session.save() == .nothingToSave)
        try flow.edit("Dropped")
        flow.unlock.lock()
        #expect(await flow.session.save() == .nothingToSave)
        #expect(try Data(contentsOf: flow.url) == original)
        #expect(!Self.exists(flow.backups))
    }

    @Test("The file changed elsewhere, to something else than a vault: nothing is overwritten, the merge says it, the edit and Save stay")
    func conflict() async throws {
        let flow = try await Flow()
        try flow.edit("Mine")
        let theirs = Data("saved by another device".utf8)
        try theirs.write(to: flow.url, options: .atomic)
        let outcome = await flow.session.save()
        guard case .failed(.conflict) = outcome else {
            Issue.record("no conflict: \(outcome)")
            return
        }
        let merge = try #require(flow.session.merges.flow)
        await merge.task?.value
        #expect(merge.step == .failed(.open(.notADatabase)) && flow.unlock.saveFailure == nil)
        merge.dismiss()
        #expect(try Data(contentsOf: flow.url) == theirs)
        #expect(flow.unlock.database?.root.name == "Mine")
        #expect(flow.unlock.hasUnsavedChanges)
        #expect(!flow.unlock.isSaving)
        try flow.edit("Still editable")
        #expect(flow.unlock.database?.root.name == "Still editable")
    }

    @Test("A vault read from KDBX 3.1 is never saved in place: refused, said, the file and the edit untouched")
    func kdbx31() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let url = sandbox.folder.appending(path: "Old.kdbx")
        let original = try DatabaseOpenerTests.fixture("keepassxc-2.7.6/password.kdbx")
        try original.write(to: url)
        let unlock = UnlockModel(backups: sandbox.folder.appending(path: "Backups"))
        let session = VaultSession(vaults: VaultsModelTests.patient(sandbox.store), unlock: unlock)
        session.picked(url)
        unlock.password = try DatabaseOpenerTests.password()
        await VaultSessionTests.unlockAndWait(session)
        #expect(unlock.database?.formatVersion == FormatVersion(major: 3, minor: 1))
        #expect(!unlock.canBeSaved, "said before the save")
        var root = try #require(unlock.database?.root)
        root.name = "Edited"
        try unlock.update(root)
        #expect(await session.save() == .failed(.serialization(.kdbx3RequiresUpgrade)))
        #expect(unlock.saveFailure?.problem == .write(.serialization(.kdbx3RequiresUpgrade)))
        #expect(try Data(contentsOf: url) == original)
        #expect(unlock.hasUnsavedChanges)
        #expect(unlock.database?.root.name == "Edited")
    }

    // MARK: Moved while open (#279)

    @Test("Moved while open, twice, with a save between: each save goes to the new place, nothing appears at the old one")
    func movedThenSaved() async throws {
        let flow = try await Flow()
        try flow.edit("After the move")
        let presenter = flow.unlock.presenter
        let moved = try await flow.move(flow.url)
        guard case .saved = await flow.session.save() else {
            Issue.record("not saved: \(String(describing: flow.unlock.saveFailure))")
            return
        }
        #expect(!Self.exists(flow.url))
        #expect(try await flow.stored(at: moved) == "After the move")
        // Presented from its new place, with the access that the bookmark gave.
        #expect(flow.unlock.presenter != nil && flow.unlock.presenter !== presenter)
        #expect(flow.unlock.presenter?.presentedItemURL?.lastPathComponent == moved.lastPathComponent)
        #expect(presenter?.isPresenting == false)
        let row = try #require(flow.session.row)
        #expect(flow.session.vaults.library.records.map(\.name) == [moved.lastPathComponent])
        #expect(flow.session.vaults.library.records.map(\.id) == [row])
        // The save replaced the file: the bookmark must follow the new one.
        try flow.edit("After the second move")
        let again = try await flow.move(moved)
        guard case .saved = await flow.session.save() else {
            Issue.record("not saved: \(String(describing: flow.unlock.saveFailure))")
            return
        }
        #expect(!Self.exists(moved))
        #expect(try await flow.stored(at: again) == "After the second move")
    }

    @Test("Moved while open, then locked and unlocked on the same screen: it opens")
    func movedThenReopened() async throws {
        let flow = try await Flow()
        let moved = try await flow.move(flow.url)
        flow.unlock.lock()
        try await flow.reopen()
        #expect(flow.unlock.fileURL?.lastPathComponent == moved.lastPathComponent)
        #expect(flow.session.vaults.library.records.map(\.name) == [moved.lastPathComponent])
    }

    @Test("Moved while open and another file put in its place: that file is never overwritten, the edit is not lost")
    func replacedByAnother() async throws {
        let flow = try await Flow()
        try flow.edit("Mine")
        let moved = try await flow.move(flow.url)
        let other = Data("another file".utf8)
        try other.write(to: flow.url)
        let outcome = await flow.session.save()
        #expect(try Data(contentsOf: flow.url) == other)
        if case .saved = outcome {
            #expect(try await flow.stored(at: moved) == "Mine")
        } else {
            #expect(flow.unlock.hasUnsavedChanges)
            #expect(flow.unlock.database?.root.name == "Mine")
        }
    }

    @Test("Deleted in the Files app (moved to its trash): the save does not follow it there and says it is not found")
    func trashed() async throws {
        let flow = try await Flow()
        try flow.edit("Mine")
        let trash = flow.sandbox.folder.appending(path: ".Trash")
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
        let trashed = try await flow.move(flow.url, to: ".Trash/\(flow.url.lastPathComponent)")
        let original = try Data(contentsOf: trashed)
        #expect(await flow.session.save() == .failed(.currentFileUnreadable(.notFound)))
        #expect(try Data(contentsOf: trashed) == original)
        #expect(flow.unlock.hasUnsavedChanges)
    }

    // MARK: Stopping

    @Test("Another program holds the file: Stop ends the wait at once, nothing is written then or later; Save works again")
    func stopWhileWaiting() async throws {
        let flow = try await Flow()
        let original = try Data(contentsOf: flow.url)
        try flow.edit("Mine")
        let other = try await OtherWriter(holding: flow.url)
        let save = Task { await flow.session.save() }
        await StorageTests.until("the save starts") { flow.unlock.isSaving }
        #expect(flow.unlock.canStopSaving)
        flow.unlock.stopSaving()
        // The other program still holds the file.
        #expect(await save.value == .stopped)
        #expect(flow.unlock.hasUnsavedChanges)
        #expect(!flow.unlock.isSaving)
        #expect(flow.unlock.saveFailure == nil, "the user asked for it")
        #expect(await other.finish())
        #expect(try Data(contentsOf: flow.url) == original)
        guard case .saved = await flow.session.save() else {
            Issue.record("not saved: \(String(describing: flow.unlock.saveFailure))")
            return
        }
        #expect(try await flow.stored(at: flow.url) == "Mine")
    }
}
