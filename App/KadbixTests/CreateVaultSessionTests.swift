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
    static func create(
        _ session: VaultSession, in sandbox: VaultsModelTests.Sandbox, named name: String = "Fresh", keyFile: URL? = nil
    ) async throws -> URL {
        session.createNew()
        let model = try #require(session.creation)
        model.name = name
        model.keyFileURL = keyFile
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

/// Without a master password (owner, 2026-12-29, #42), and with what `develop` brought.
extension CreateVaultSessionTests {
    @Test("Created without a password: open at once, Face ID not offered; locked, it opens again on an empty field")
    func emptyPassword() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let session = Self.session(sandbox)
        session.createNew()
        let model = try #require(session.creation)
        model.create()
        model.createWithoutPassword(.opensForAnyone)
        await model.task?.value
        let file = try #require(model.temporaryFile)
        let url = sandbox.folder.appending(path: file.lastPathComponent)
        try FileManager.default.moveItem(at: file, to: url)
        model.isChoosingPlace = false
        model.placed(.success(url))
        await model.task?.value
        await Self.open(session)
        #expect(session.isOpened && session.biometricOffer == nil, "nothing to put behind Face ID")
        session.requestLock()
        #expect(session.unlock.phase == .locked)
        await VaultSessionTests.unlockAndWait(session)
        #expect(session.isOpened && session.biometricOffer == nil)
        #expect(session.vaults.library.records.first?.biometrics == nil)
    }

    @Test("The unlock button and Return are not held back by an empty field (source scan)")
    func unlockOnEmptyField() throws {
        let view = try String(contentsOf: DesignSystemTests.app.appending(path: "Kadbix/Views/UnlockView.swift"), encoding: .utf8)
        #expect(try DesignSystemTests.count(#"\.kadbixPrimaryAction\(\)\s*\.disabled\(model\.phase == \.opening\)"#, in: view) == 1)
        #expect(try DesignSystemTests.count(#"\.onSubmit \{ model\.unlock\(\) \}"#, in: view) == 1)
    }

    @Test("A vault whose password was taken away elsewhere: opened on an empty field, the stored one is forgotten")
    func storedPasswordOutdated() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let store = BiometricUnlockTests.FakeStore()
        let session = try BiometricUnlockTests.session(sandbox, store: store, password: "")
        let file = try sandbox.file("A.kdbx")
        let row = try session.vaults.recordOpened(file)
        #expect(session.vaults.enableBiometrics("old", for: row))
        session.picked(file)
        await BiometricUnlockTests.unlock(session, with: "")
        #expect(session.isOpened && session.biometricOffer == nil)
        #expect(store.stored.isEmpty && session.vaults.library.records.first?.biometrics == nil)
    }

    @Test("An empty field tried on a vault that has a password: refused, and the password behind Face ID stays")
    func emptyFieldRefused() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let store = BiometricUnlockTests.FakeStore()
        let session = try BiometricUnlockTests.session(sandbox, store: store)
        let file = try sandbox.file("A.kdbx")
        let row = try session.vaults.recordOpened(file)
        #expect(session.vaults.enableBiometrics("right", for: row))
        session.picked(file)
        await BiometricUnlockTests.unlock(session, with: "")
        #expect(session.unlock.phase == .failed(.wrongPassword))
        #expect(store.stored[row] == "right" && session.vaults.library.records.first?.biometrics == .enabled)
    }

    // MARK: With what develop brought (#331, #302)

    @Test("Nobody touches the app for 5 minutes with the sheet up: what was typed goes, the sheet stays")
    func idleLock() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let session = Self.session(sandbox)
        session.createNew()
        let model = try #require(session.creation)
        CreateVaultTests.fill(model)
        #expect(!session.isOpened)
        session.lockWhenIdle()
        #expect(model.password.isEmpty && model.confirmation.isEmpty && session.creation != nil)
        // The system's dialog up: the key goes too.
        CreateVaultTests.fill(model)
        await CreateVaultTests.encrypted(model)
        session.lockWhenIdle()
        #expect(!model.holdsSecret)
        let file = try #require(model.temporaryFile)
        model.isChoosingPlace = false
        model.placed(.success(file))
        #expect(model.failure == .unchecked)
    }

    @Test("What's New and Languages wait for the sheet, and for the vault it created")
    func holdsLaunchWindows() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let session = Self.session(sandbox)
        #expect(!session.holdsLaunchWindows)
        session.createNew()
        #expect(session.holdsLaunchWindows)
        session.creation = nil
        #expect(!session.holdsLaunchWindows)
        _ = try await Self.create(session, in: sandbox)
        #expect(session.creation == nil && session.holdsLaunchWindows, "between the sheet and the vault")
    }
}

/// A created vault always gets its row, whatever comes between the sheet and the open vault (review of CodeRabbit).
extension CreateVaultSessionTests {
    static func names(_ session: VaultSession) -> Set<String> { Set(session.vaults.library.records.map(\.name)) }

    @Test("Locked while the created vault opens: listed, not opened")
    func lockedWhileOpening() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let session = Self.session(sandbox)
        _ = try await Self.create(session, in: sandbox)
        session.creationClosed()
        #expect(session.unlock.phase == .opening)
        session.deviceLocked()
        #expect(!session.isOpened && Self.names(session) == ["Fresh.kdbx"])
        #expect(session.unlisted.isEmpty)
    }

    @Test("Opened but not listed, its bookmark refused: listed when the app comes back, once")
    func openedNotListed() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let session = Self.session(sandbox)
        let url = try await Self.create(session, in: sandbox)
        session.creationClosed()
        await session.unlock.openTask?.value
        let aside = sandbox.folder.appending(path: "aside")
        try FileManager.default.moveItem(at: url, to: aside)
        session.unlockChanged()
        #expect(session.isOpened && session.vaults.library.records.isEmpty)
        try FileManager.default.moveItem(at: aside, to: url)
        session.scenePhaseChanged(.active)
        #expect(Self.names(session) == ["Fresh.kdbx"])
        // Listed: taken off the list by the user, it does not come back.
        session.vaults.remove(try #require(session.vaults.library.records.first).id)
        session.scenePhaseChanged(.active)
        #expect(session.vaults.library.records.isEmpty)
    }

    @Test("Opened but not listed, then given its row by a save: taken off the list, it does not come back")
    func removedAfterSave() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let session = Self.session(sandbox)
        let url = try await Self.create(session, in: sandbox)
        session.creationClosed()
        await session.unlock.openTask?.value
        let aside = sandbox.folder.appending(path: "aside")
        try FileManager.default.moveItem(at: url, to: aside)
        session.unlockChanged()
        try FileManager.default.moveItem(at: aside, to: url)
        // As the save of a vault without a row does (`VaultSession+Saving.swift`).
        let row = try #require(await session.vaults.add(url))
        session.remove(row)
        session.scenePhaseChanged(.active)
        #expect(!session.isOpened && session.vaults.library.records.isEmpty)
    }

    @Test("Two created vaults that could not be listed: both are, later")
    func twoListedLater() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let session = Self.session(sandbox)
        let aside = sandbox.folder.appending(path: "aside")
        try FileManager.default.createDirectory(at: aside, withIntermediateDirectories: true)
        var files: [URL] = []
        for name in ["First", "Second"] {
            let url = try await Self.create(session, in: sandbox, named: name)
            try FileManager.default.moveItem(at: url, to: aside.appending(path: url.lastPathComponent))
            session.deviceLocked()
            files.append(url)
        }
        #expect(session.vaults.library.records.isEmpty)
        for url in files { try FileManager.default.moveItem(at: aside.appending(path: url.lastPathComponent), to: url) }
        session.scenePhaseChanged(.active)
        #expect(Self.names(session) == ["First.kdbx", "Second.kdbx"])
    }

    @Test("Listed as the saved list becomes readable again: the key file goes to the row that stays")
    func keyFileOnOlderRow() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let older = try VaultsModelTests.patient(sandbox.store).recordOpened(sandbox.file("Fresh.kdbx"))
        let path = sandbox.store.file.path(percentEncoded: false)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: path)
        let session = Self.session(sandbox)
        #expect(!session.vaults.canSave)
        _ = try await Self.create(session, in: sandbox, keyFile: sandbox.file("any.key"))
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: path)
        session.deviceLocked()
        let row = try #require(session.vaults.library.records.first)
        #expect(session.vaults.library.records.count == 1 && row.id == older && row.keyFileBookmark != nil)
    }
}
