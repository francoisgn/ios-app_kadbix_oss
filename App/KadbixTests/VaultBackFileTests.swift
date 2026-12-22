// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import Kadbix

/// The unlocked vault recognised by its file (`ui.vault_back`, #253): its row after a merge, and "Open Vault" on it.
@MainActor
@Suite("The unlocked vault, by its file (ui.vault_back)", .timeLimit(.minutes(1)))
struct VaultBackFileTests {
    @Test("A row whose id was replaced by the saved list's is still the unlocked vault's: found by its file")
    func unlockedRowAfterMerge() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        try VaultsModelTests.patient(sandbox.store).recordOpened(sandbox.file("A.kdbx"))
        let list = sandbox.store.file.path(percentEncoded: false)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: list)
        let session = try VaultSessionTests.session(sandbox)
        session.picked(try sandbox.file("A.kdbx"))
        await VaultSessionTests.unlockAndWait(session)
        let before = try #require(session.unlockedRow)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: list)
        session.vaults.setSort(.name)
        let saved = try #require(session.vaults.library.records.first?.id)
        try #require(saved != before, "the saved row's id won")
        #expect(session.unlockedRow == saved)
        session.path = []
        #expect(session.isOpened, "still listed, so still unlocked")
    }

    @Test("Open Vault on the unlocked vault's own file shows it again without a password; its edits are kept")
    func pickedAgain() async throws {
        let fixture = try await VaultBackFixture()
        let session = fixture.session
        let opens = session.unlock.opens
        session.path = []
        session.openNew()
        session.picked(try fixture.sandbox.file("A.kdbx"))
        #expect(fixture.isOpened)
        #expect(session.unlock.opens == opens)
        #expect(session.path == [.vault])
        try fixture.edit()
        session.openNew()
        session.picked(try fixture.sandbox.file("A.kdbx"))
        #expect(session.unlock.hasUnsavedChanges)
        #expect(!session.leaveRefused, "nothing was refused")
    }

    @Test("Open Vault on another file locks, even one with the same name; Locate… from another row too")
    func pickedOther() async throws {
        let fixture = try await VaultBackFixture()
        let session = fixture.session
        let folder = fixture.sandbox.folder.appending(path: "elsewhere")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let twin = folder.appending(path: "A.kdbx")
        try FileManager.default.copyItem(at: fixture.sandbox.file("A.kdbx"), to: twin)
        session.path = []
        session.openNew()
        session.picked(twin)
        #expect(session.unlock.phase == .locked)
        #expect(session.unlock.fileURL == twin)
        VaultSessionTests.lockAndLeave(session)
        await session.open(fixture.vaultA)
        await VaultSessionTests.unlockAndWait(session)
        session.path = []
        session.locate(fixture.vaultB)
        session.picked(try fixture.sandbox.file("A.kdbx"))
        #expect(session.unlock.phase == .locked, "row B is being pointed at this file: it opens as usual")
        #expect(session.row == fixture.vaultB.id)
    }

    @Test("Open Vault on the unlocked vault's path shows the vault in memory, even after the file was replaced on disk")
    func pickedAfterReplacement() async throws {
        let fixture = try await VaultBackFixture()
        let session = fixture.session
        session.path = []
        session.openNew()
        session.picked(try fixture.sandbox.file("A.kdbx", bytes: 200))
        #expect(fixture.isOpened, "same as its row; a file changed elsewhere is LOT-041")
        #expect(session.path == [.vault])
    }

    @Test("A refused pop drops nothing: an editor stays open, and a vault without a row stays unlocked with its edits")
    func refusedPopKeepsAll() async throws {
        let fixture = try await VaultBackFixture()
        let session = fixture.session
        try fixture.edit()
        session.newEntry(in: try EntryEditorTests.outline(session.unlock).id)
        try #require(session.editor != nil)
        session.path = []
        #expect(session.editor != nil)
        try fixture.expectKept("with an editor open")
        session.leaveRefused = false
        // Removed from the list itself: the session's own Remove refuses.
        session.vaults.remove(fixture.vaultA.id)
        try #require(session.unlockedRow == nil)
        session.path = []
        try fixture.expectKept("without a row")
    }
}
