// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit
import Testing
@testable import Kadbix

/// Creating a vault from My Vaults (LOT-043): the vault opens once the sheet is gone, is listed, and nothing of the sheet
/// outlives a lock.
@MainActor
@Suite("Create a vault from My Vaults", .timeLimit(.minutes(2)))
struct CreateVaultSessionTests {
    /// Creates a vault through the session, as the sheet and the dialog do, up to the moment the sheet is gone.
    static func create(_ session: VaultSession, in sandbox: VaultsModelTests.Sandbox, named name: String = "Fresh") async throws -> URL {
        session.createNew()
        let model = try #require(session.creation)
        model.name = name
        CreateVaultTests.fill(model)
        await CreateVaultTests.encrypted(model)
        let file = try #require(model.temporaryFile)
        let url = sandbox.folder.appending(path: file.lastPathComponent)
        try? FileManager.default.removeItem(at: url)
        try FileManager.default.moveItem(at: file, to: url)
        model.isChoosingPlace = false
        model.placed(.success(url))
        await model.task?.value
        return url
    }

    static func session(_ sandbox: VaultsModelTests.Sandbox) -> VaultSession {
        VaultSession(
            vaults: VaultsModelTests.patient(sandbox.store, biometricStore: BiometricUnlockTests.FakeStore()), unlock: UnlockModel())
    }

    static func open(_ session: VaultSession) async {
        session.creationClosed()
        await session.unlock.openTask?.value
        session.unlockChanged()
    }

    @Test("A created vault opens once the sheet is gone, with no second unlock, joins the list, and saves")
    func opensAfterCreation() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let session = Self.session(sandbox)
        let url = try await Self.create(session, in: sandbox)
        #expect(session.creation == nil && !session.isOpened)
        await Self.open(session)
        #expect(session.isOpened && session.path == [.vault])
        #expect(session.unlock.title == "Fresh")
        #expect(session.vaults.library.records.map(\.name) == [url.lastPathComponent])
        #expect(session.biometricOffer?.kind == .faceID, "offered as after a first unlock")
        #expect(session.unlock.saving?.fingerprint.sameContents(
            as: VaultFingerprint(contents: try Data(contentsOf: url), modificationDate: nil)) == true)
    }

    @Test("The file of a listed vault is replaced: its password, key file and save record go at once, before the check")
    func replacesListedVault() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let session = Self.session(sandbox)
        let row = try session.vaults.recordOpened(sandbox.file("Fresh.kdbx"))
        #expect(session.vaults.enableBiometrics("old password", for: row))
        session.vaults.rememberKeyFile(try sandbox.file("old.key"), for: row)
        #expect(session.vaults.library.records.first?.keyFileBookmark != nil)
        let model = try await Self.choosingPlace(session)
        model.isChoosingPlace = false
        // Not the new vault: the check fails, and the old secrets are gone all the same.
        model.placed(.success(sandbox.folder.appending(path: "Fresh.kdbx")))
        #expect(session.vaults.library.records.first?.biometrics == nil)
        #expect(session.vaults.library.records.first?.keyFileBookmark == nil)
        #expect(session.vaults.biometricStore.storedVaults().isEmpty)
        await model.task?.value
        #expect(model.failure == .engine(.otherContents))
    }

    @Test("A created vault that cannot be listed at the lock is listed when the app comes back")
    func listedLater() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let session = Self.session(sandbox)
        let url = try await Self.create(session, in: sandbox)
        let aside = sandbox.folder.appending(path: "aside")
        try FileManager.default.moveItem(at: url, to: aside)
        session.deviceLocked()
        #expect(session.vaults.library.records.isEmpty)
        try FileManager.default.moveItem(at: aside, to: url)
        session.scenePhaseChanged(.active)
        #expect(session.vaults.library.records.map(\.name) == ["Fresh.kdbx"])
    }

    @Test("The app goes to the background: the sheet's passwords are erased; a device lock drops a vault not opened yet")
    func leavesTheScreen() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let session = Self.session(sandbox)
        session.createNew()
        let model = try #require(session.creation)
        CreateVaultTests.fill(model)
        session.scenePhaseChanged(.inactive)
        #expect(!model.password.isEmpty)
        session.scenePhaseChanged(.background)
        #expect(model.password.isEmpty && model.confirmation.isEmpty)
        session.scenePhaseChanged(.active)
        session.creation = nil
        _ = try await Self.create(session, in: sandbox)
        session.deviceLocked()
        session.creationClosed()
        #expect(session.unlock.phase == .noFile && session.path.isEmpty)
        #expect(session.vaults.library.records.map(\.name) == ["Fresh.kdbx"], "its file is there: listed, not opened")
    }

    @Test("With unsaved changes in the open vault, nothing starts and the reason shows")
    func unsavedChanges() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let session = Self.session(sandbox)
        _ = try await Self.create(session, in: sandbox)
        await Self.open(session)
        session.unlock.hasUnsavedChanges = true
        session.createNew()
        #expect(session.creation == nil && session.leaveRefused)
    }

    /// The sheet of `session`, filled in, with the dialog up.
    static func choosingPlace(_ session: VaultSession) async throws -> CreateVaultModel {
        session.createNew()
        let model = try #require(session.creation)
        CreateVaultTests.fill(model)
        await CreateVaultTests.encrypted(model)
        #expect(model.step == .choosingPlace)
        return model
    }

    @Test("A device lock while the dialog is up: the passwords and the key go, and the file that lands is not called created")
    func lockWhileChoosing() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let session = Self.session(sandbox)
        let model = try await Self.choosingPlace(session)
        #expect(session.hasOpenVault, "a key is in memory: the app stays awake to hear the device lock")
        session.deviceLocked()
        #expect(model.password.isEmpty && model.confirmation.isEmpty)
        let file = try #require(model.temporaryFile)
        model.isChoosingPlace = false
        model.placed(.success(file))
        #expect(model.failure == .unchecked && model.step == .editing)
        session.creationClosed()
        #expect(!session.isOpened && !session.hasOpenVault)
    }

    @Test("A device lock while the file is read back: stopped, not called created, nothing opens")
    func lockWhileChecking() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let session = Self.session(sandbox)
        let model = try await Self.choosingPlace(session)
        let file = try #require(model.temporaryFile)
        let url = sandbox.folder.appending(path: file.lastPathComponent)
        try FileManager.default.moveItem(at: file, to: url)
        model.isChoosingPlace = false
        model.placed(.success(url))
        #expect(model.step == .checking)
        session.deviceLocked()
        await model.task?.value
        #expect(model.failure == .unchecked && model.password.isEmpty)
        session.creationClosed()
        #expect(!session.isOpened)
        #expect(FileManager.default.fileExists(atPath: url.path(percentEncoded: false)), "whole, and not ours to judge: kept")
    }

    @Test("A key file is remembered on the new vault's row, for its next unlock")
    func keyFileRemembered() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let session = Self.session(sandbox)
        let model = try await Self.choosingPlace(session)
        model.placeCancelled()
        model.keyFileURL = try sandbox.file("any.key")
        await CreateVaultTests.encrypted(model)
        let file = try #require(model.temporaryFile)
        let url = sandbox.folder.appending(path: file.lastPathComponent)
        try FileManager.default.moveItem(at: file, to: url)
        model.isChoosingPlace = false
        model.placed(.success(url))
        await model.task?.value
        await Self.open(session)
        #expect(session.isOpened)
        #expect(session.vaults.library.records.first?.keyFileBookmark != nil)
    }

    @Test("A vault left open locks when the new one opens; both are listed")
    func replacesOpenVault() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let session = Self.session(sandbox)
        _ = try await Self.create(session, in: sandbox, named: "First")
        await Self.open(session)
        session.declineBiometricOffer()
        let first = try #require(session.unlockedRow)
        session.path = []
        #expect(session.unlockedRow == first, "left open behind My Vaults")
        _ = try await Self.create(session, in: sandbox, named: "Second")
        #expect(session.unlockedRow == first, "open until the new one is")
        await Self.open(session)
        #expect(session.unlock.title == "Second" && session.unlockedRow != first)
        #expect(Set(session.vaults.library.records.map(\.name)) == ["First.kdbx", "Second.kdbx"])
    }
}
