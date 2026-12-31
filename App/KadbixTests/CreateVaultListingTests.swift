// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit
import Testing
@testable import Kadbix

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
        await Self.lock(session)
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
        await session.recording?.value
        #expect(session.isOpened && session.vaults.library.records.isEmpty)
        try FileManager.default.moveItem(at: aside, to: url)
        await Self.comeBack(session)
        #expect(Self.names(session) == ["Fresh.kdbx"])
        // Listed: taken off the list by the user, it does not come back.
        session.vaults.remove(try #require(session.vaults.library.records.first).id)
        await Self.comeBack(session)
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
        await session.recording?.value
        try FileManager.default.moveItem(at: aside, to: url)
        // As the save of a vault without a row does (`VaultSession+Saving.swift`).
        let row = try #require(await session.vaults.add(url))
        session.remove(row)
        await Self.comeBack(session)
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
            await Self.lock(session)
            files.append(url)
        }
        #expect(session.vaults.library.records.isEmpty)
        for url in files { try FileManager.default.moveItem(at: aside.appending(path: url.lastPathComponent), to: url) }
        await Self.comeBack(session)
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
        await Self.lock(session)
        let row = try #require(session.vaults.library.records.first)
        #expect(session.vaults.library.records.count == 1 && row.id == older && row.keyFileBookmark != nil)
    }

    @Test("The app leaves between the sheet and the vault: the password goes, the vault opens all the same")
    func leavesBeforeTheVaultOpens() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let session = Self.session(sandbox)
        _ = try await Self.create(session, in: sandbox)
        #expect(session.created?.password.isEmpty == false)
        session.scenePhaseChanged(.background)
        #expect(session.created?.password.isEmpty == true)
        await Self.open(session)
        #expect(session.isOpened && session.biometricOffer == nil)
    }

    @Test("A lock does not wait for the listing: the open vault is locked before a storage service is asked")
    func lockDoesNotWait() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let session = Self.session(sandbox)
        _ = try await Self.create(session, in: sandbox, named: "First")
        await Self.open(session)
        session.path = []
        _ = try await Self.create(session, in: sandbox, named: "Second")
        #expect(session.isOpened && session.created != nil)
        session.deviceLocked()
        #expect(!session.isOpened && Self.names(session) == ["First.kdbx"], "locked, and not listed yet")
        await session.listing?.value
        #expect(Self.names(session) == ["First.kdbx", "Second.kdbx"])
    }
}

/// A storage service that answers when the test says so (#391). It holds its first answer about `held`.
final class SlowService: @unchecked Sendable {
    enum Question { case file, keyFile }
    private let held: Question
    private let lock = NSLock()
    private var isHeld = false
    let asked = TestEvent()
    let answer = Meeting("the service answers")

    init(holding held: Question) { self.held = held }

    func access(limit: Duration = .seconds(90)) -> VaultsModel.StorageService {
        VaultsModel.StorageService(
            file: { url in
                self.hold(.file)
                return try VaultProbe.vaultFile(for: url)
            },
            // Its name, to tell which key file was remembered.
            keyFile: { url in
                self.hold(.keyFile)
                return Data(url.lastPathComponent.utf8)
            },
            limit: limit)
    }

    private func hold(_ question: Question) {
        let holds = lock.withLock {
            defer { if question == held { isHeld = true } }
            return question == held && !isHeld
        }
        guard holds else { return }
        asked.signal()
        answer.wait()
    }
}

extension CreateVaultSessionTests {
    static func session(_ sandbox: VaultsModelTests.Sandbox, service: VaultsModel.StorageService) -> VaultSession {
        let session = VaultSession(
            vaults: VaultsModel(store: sandbox.store, biometricStore: BiometricUnlockTests.FakeStore(), service: service),
            unlock: UnlockModel())
        session.prepareNewVault = CreateVaultTests.prepareLight
        return session
    }

    static func keyFileName(_ session: VaultSession) -> String? {
        session.vaults.library.records.first?.keyFileBookmark.flatMap { String(bytes: $0, encoding: .utf8) }
    }

    @Test("Another vault created at the same place while the service still answers for the first: listed, with its own key file")
    func samePlaceTwice() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let slow = SlowService(holding: .file)
        let session = Self.session(sandbox, service: slow.access())
        _ = try await Self.create(session, in: sandbox, keyFile: sandbox.file("first.key"))
        session.deviceLocked()
        #expect(await slow.asked.wait())
        _ = try await Self.create(session, in: sandbox, keyFile: sandbox.file("second.key"))
        session.deviceLocked()
        slow.answer.signal()
        await session.listing?.value
        #expect(Self.names(session) == ["Fresh.kdbx"] && Self.keyFileName(session) == "second.key")
        #expect(session.unlisted.isEmpty)
    }

    @Test("The key file's service is slow: the vault is listed at once, its key file once it has answered")
    func slowKeyFile() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let slow = SlowService(holding: .keyFile)
        let session = Self.session(sandbox, service: slow.access())
        _ = try await Self.create(session, in: sandbox, keyFile: sandbox.file("any.key"))
        session.deviceLocked()
        #expect(await slow.asked.wait())
        #expect(Self.names(session) == ["Fresh.kdbx"] && Self.keyFileName(session) == nil)
        slow.answer.signal()
        await session.listing?.value
        #expect(Self.keyFileName(session) == "any.key")
    }

    @Test("The key file's service never answers: the vault is listed, without a remembered key file")
    func silentKeyFile() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let slow = SlowService(holding: .keyFile)
        defer { slow.answer.signal() }
        let vaults = VaultsModel(
            store: sandbox.store, biometricStore: BiometricUnlockTests.FakeStore(), service: slow.access(limit: .seconds(10)))
        let url = try sandbox.file("Fresh.kdbx")
        let keyFile = try sandbox.file("any.key")
        let isDone = await vaults.list(url, keyFile: { keyFile }, if: { true })
        #expect(!isDone, "to be tried again")
        #expect(vaults.library.records.map(\.name) == ["Fresh.kdbx"])
        #expect(vaults.library.records.first?.keyFileBookmark == nil)
    }

    @Test("A key file's answer that comes once another vault is open at that place is dropped")
    func lateKeyFile() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let slow = SlowService(holding: .keyFile)
        let session = Self.session(sandbox, service: slow.access())
        _ = try await Self.create(session, in: sandbox, keyFile: sandbox.file("first.key"))
        session.deviceLocked()
        #expect(await slow.asked.wait())
        // The second one has no key file, and opens.
        _ = try await Self.create(session, in: sandbox)
        await Self.open(session)
        #expect(session.isOpened)
        slow.answer.signal()
        await session.listing?.value
        #expect(Self.names(session) == ["Fresh.kdbx"] && Self.keyFileName(session) == nil)
    }
}
