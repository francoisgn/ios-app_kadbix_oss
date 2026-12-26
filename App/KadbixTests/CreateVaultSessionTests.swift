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

    @Test("A vault created over a listed one: the old password of that row leaves the Keychain")
    func replacesListedVault() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let session = Self.session(sandbox)
        let row = try session.vaults.recordOpened(sandbox.file("Fresh.kdbx"))
        #expect(session.vaults.enableBiometrics("old password", for: row))
        _ = try await Self.create(session, in: sandbox)
        session.creationClosed()
        #expect(session.vaults.library.records.first?.biometrics == nil)
        #expect(session.vaults.biometricStore.storedVaults().isEmpty)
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
}
