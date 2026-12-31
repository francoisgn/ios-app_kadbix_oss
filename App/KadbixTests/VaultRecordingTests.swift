// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import Kadbix

/// The row of a vault that opened, and its key file, asked of a storage service that is slow or does not answer (#399).
@MainActor
@Suite("Listing a vault that opened", .timeLimit(.minutes(2)))
struct VaultRecordingTests {
    static func session(
        _ sandbox: VaultsModelTests.Sandbox, service: VaultsModel.StorageService, store: BiometricUnlockTests.FakeStore = .init()
    ) throws -> VaultSession {
        let database = try UnlockModelTests.database()
        return VaultSession(
            vaults: VaultsModel(
                store: sandbox.store, probe: VaultProbeTests.patientCheck, resolver: VaultProbeTests.patientResolve,
                biometricStore: store, service: service),
            unlock: UnlockModel { _, _ in .success(.inMemory(database)) })
    }

    /// Opens what the session chose, as the unlock screen does, and waits for no storage service.
    static func open(_ session: VaultSession) async {
        session.unlock.password = "right"
        session.unlock.unlock()
        await session.unlock.openTask?.value
        session.unlockChanged()
    }

    static func names(_ session: VaultSession) -> [String] { session.vaults.library.records.map(\.name) }

    @Test("The service does not answer: the vault is open and locks; an answer that comes after the lock is dropped")
    func silentService() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let slow = SlowService(holding: .file)
        let session = try Self.session(sandbox, service: slow.access())
        session.picked(try sandbox.file("A.kdbx"))
        await Self.open(session)
        #expect(await slow.asked.wait())
        #expect(session.isOpened && session.path == [.vault] && session.vaults.library.records.isEmpty)
        #expect(session.biometricOffer == nil)
        session.requestLock()
        #expect(session.unlock.phase == .locked)
        slow.answer.signal()
        await session.recording?.value
        #expect(session.vaults.library.records.isEmpty && session.unrecorded == nil)
    }

    @Test("The key file's service alone does not answer: the row is there, the key file once it has answered")
    func slowKeyFile() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let slow = SlowService(holding: .keyFile)
        let session = try Self.session(sandbox, service: slow.access())
        session.picked(try sandbox.file("A.kdbx"))
        session.unlock.setKeyFile(try sandbox.file("a.key"))
        await Self.open(session)
        #expect(await slow.asked.wait())
        #expect(Self.names(session) == ["A.kdbx"] && session.unlockedRow == session.vaults.library.records.first?.id)
        #expect(session.biometricOffer != nil, "it has its row")
        #expect(session.vaults.library.records.first?.keyFileBookmark == nil)
        slow.answer.signal()
        await session.recording?.value
        #expect(CreateVaultSessionTests.keyFileName(session) == "a.key")
    }

    @Test("Locked, then opened without the key file: the late answer about it is dropped")
    func lateKeyFile() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let slow = SlowService(holding: .keyFile)
        let session = try Self.session(sandbox, service: slow.access())
        let file = try sandbox.file("A.kdbx")
        session.picked(file)
        session.unlock.setKeyFile(try sandbox.file("a.key"))
        await Self.open(session)
        let first = session.recording
        #expect(await slow.asked.wait())
        session.requestLock()
        session.picked(file)
        await Self.open(session)
        await session.recording?.value
        slow.answer.signal()
        await first?.value
        #expect(session.isOpened && Self.names(session) == ["A.kdbx"])
        #expect(session.vaults.library.records.first?.keyFileBookmark == nil)
    }

    @Test("A merge changed the key while the old key file was still asked for: the new one stays (#41)")
    func keyChangedMeanwhile() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let slow = SlowService(holding: .keyFile)
        let session = try Self.session(sandbox, service: slow.access())
        session.picked(try sandbox.file("A.kdbx"))
        session.unlock.setKeyFile(try sandbox.file("old.key"))
        await Self.open(session)
        #expect(await slow.asked.wait())
        let new = try sandbox.file("new.key")
        await session.keyChanged(.init(keyFile: new), of: try #require(session.unlockedRow))
        #expect(CreateVaultSessionTests.keyFileName(session) == "new.key")
        slow.answer.signal()
        await session.recording?.value
        #expect(CreateVaultSessionTests.keyFileName(session) == "new.key")
    }

    /// Refuses the first bookmark of a vault, then gives them.
    final class RefusingOnce: @unchecked Sendable {
        private let lock = NSLock()
        private var hasRefused = false

        var service: VaultsModel.StorageService {
            VaultsModel.StorageService(file: { url in
                let refuses = self.lock.withLock {
                    defer { self.hasRefused = true }
                    return !self.hasRefused
                }
                if refuses { throw CocoaError(.fileReadUnknown) }
                return try VaultProbe.vaultFile(for: url)
            }, limit: VaultProbeTests.patience)
        }
    }

    @Test("Not listed when it opened: tried again when the app comes back, and the password has not waited")
    func triedAgain() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let session = try Self.session(sandbox, service: RefusingOnce().service)
        session.picked(try sandbox.file("A.kdbx"))
        session.unlock.setKeyFile(try sandbox.file("a.key"))
        await Self.open(session)
        await session.recording?.value
        #expect(session.isOpened && session.vaults.library.records.isEmpty && session.unrecorded != nil)
        #expect(session.unlock.takeBiometricCandidate() == nil, "dropped")
        session.scenePhaseChanged(.active)
        await session.recording?.value
        #expect(Self.names(session) == ["A.kdbx"] && session.unlockedRow != nil && session.unrecorded == nil)
        #expect(session.vaults.library.records.first?.keyFileBookmark != nil)
        #expect(session.biometricOffer == nil)
        // Listed: it is not asked again.
        let done = session.recording
        session.scenePhaseChanged(.active)
        #expect(session.recording == done)
    }

    @Test("The key file is refused after Face ID was accepted: the password just stored stays")
    func keyFileRefused() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let store = BiometricUnlockTests.FakeStore()
        let asked = TestEvent(), refuse = Meeting("the service refuses")
        let service = VaultsModel.StorageService(keyFile: { _ in
            asked.signal()
            refuse.wait()
            throw CocoaError(.fileReadUnknown)
        }, limit: .seconds(90))
        let session = try Self.session(sandbox, service: service, store: store)
        session.picked(try sandbox.file("A.kdbx"))
        session.unlock.setKeyFile(try sandbox.file("a.key"))
        await Self.open(session)
        #expect(await asked.wait())
        session.acceptBiometricOffer()
        refuse.signal()
        await session.recording?.value
        #expect(store.stored.values.sorted() == ["right"])
        #expect(session.vaults.library.records.first?.biometrics == .enabled && session.unrecorded != nil)
    }

    @Test("A listed vault waits for no service: the password typed replaces the stored one at once")
    func listedAlready() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let store = BiometricUnlockTests.FakeStore()
        let slow = SlowService(holding: .file)
        defer { slow.answer.signal() }
        let session = try Self.session(sandbox, service: slow.access(), store: store)
        let file = try sandbox.file("A.kdbx")
        let row = try session.vaults.recordOpened(file)
        #expect(session.vaults.enableBiometrics("old", for: row))
        session.picked(file)
        await Self.open(session)
        #expect(store.stored == [row: "right"] && session.unlockedRow == row)
    }

    @Test("Another vault took its place while the service was asked: the late answer lists nothing")
    func replacedMeanwhile() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let slow = SlowService(holding: .file)
        let session = try Self.session(sandbox, service: slow.access())
        let file = try sandbox.file("A.kdbx")
        session.picked(file)
        session.unlock.setKeyFile(try sandbox.file("a.key"))
        await Self.open(session)
        #expect(await slow.asked.wait())
        session.vaults.fileReplaced(at: file)
        slow.answer.signal()
        await session.recording?.value
        #expect(session.isOpened && session.vaults.library.records.isEmpty)
    }

    @Test("Its key file still to be asked for, its place is taken by a new vault: not asked again")
    func replacedBeforeTheRetry() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let service = VaultsModel.StorageService(keyFile: { url in
            if url.lastPathComponent == "a.key" { throw CocoaError(.fileReadUnknown) }
            return try VaultProbe.bookmark(for: url)
        }, limit: VaultProbeTests.patience)
        let session = try Self.session(sandbox, service: service)
        session.prepareNewVault = CreateVaultTests.prepareLight
        let file = try sandbox.file("A.kdbx")
        session.picked(file)
        session.unlock.setKeyFile(try sandbox.file("a.key"))
        await Self.open(session)
        await session.recording?.value
        #expect(session.unrecorded != nil)
        session.path = []
        let model = try await CreateVaultSessionTests.choosingPlace(session)
        model.isChoosingPlace = false
        model.placed(.success(file))
        #expect(session.unrecorded == nil)
        await model.task?.value
    }

    @Test("The row comes once the user went on in the vault: Face ID is not offered over that screen")
    func noLateOffer() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let slow = SlowService(holding: .file)
        let session = try Self.session(sandbox, service: slow.access())
        session.picked(try sandbox.file("A.kdbx"))
        await Self.open(session)
        #expect(await slow.asked.wait())
        session.path.append(.entry(UUID()))
        slow.answer.signal()
        await session.recording?.value
        #expect(Self.names(session) == ["A.kdbx"] && session.biometricOffer == nil)
        #expect(session.unlock.takeBiometricCandidate() == nil, "dropped")
    }
}

/// A created vault, or the password for it, held by a storage service (reviews of #376).
extension CreateVaultSessionTests {
    @Test("A vault not listed yet is replaced by one that is not checked: that one gets no row, nor the first one's key file")
    func replacedBeforeListed() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let slow = SlowService(holding: .file)
        let session = Self.session(sandbox, service: slow.access())
        let url = try await Self.create(session, in: sandbox, keyFile: sandbox.file("first.key"))
        session.deviceLocked()
        #expect(await slow.asked.wait())
        let model = try await Self.choosingPlace(session)
        session.deviceLocked()
        let file = try #require(model.temporaryFile)
        try FileManager.default.removeItem(at: url)
        try FileManager.default.moveItem(at: file, to: url)
        model.isChoosingPlace = false
        model.placed(.success(url))
        #expect(model.failure == .unchecked)
        slow.answer.signal()
        await session.listing?.value
        #expect(session.vaults.library.records.isEmpty && session.unlisted.isEmpty)
    }
}

extension CreateVaultTests {
    /// What the encryption was handed, and what it gave.
    final class Handed: @unchecked Sendable {
        private let lock = NSLock()
        private var _password: TypedPassword?
        private var _result: Result<CreateVaultModel.Prepared, CreateVaultModel.Failure>?
        let started = TestEvent(), ended = TestEvent()
        var password: TypedPassword? { lock.withLock { _password } }
        var result: Result<CreateVaultModel.Prepared, CreateVaultModel.Failure>? { lock.withLock { _result } }

        func start(_ password: TypedPassword) {
            lock.withLock { _password = password }
            started.signal()
        }

        func end(_ result: Result<CreateVaultModel.Prepared, CreateVaultModel.Failure>) {
            lock.withLock { _result = result }
            ended.signal()
        }
    }

    enum Leaving: CaseIterable { case cancel, lock, background }

    @Test("Cancel, a lock or leaving the app while the key file does not answer: the password goes at once, and makes no vault later",
          arguments: Leaving.allCases)
    func passwordErased(_ leaving: Leaving) async throws {
        let bench = try Bench()
        let keyFile = try bench.sandbox.file("any.key")
        let other = try await OtherWriter(holding: keyFile)
        let handed = Handed()
        let model = bench.model(prepare: { request, control in
            handed.start(request.password)
            let made = await CreateVaultTests.prepareLight(request, control)
            handed.end(made)
            return made
        })
        Self.fill(model)
        model.keyFileURL = keyFile
        model.create()
        #expect(await handed.started.wait())
        let password = try #require(handed.password)
        #expect(!password.isErased)
        switch leaving {
        case .cancel: model.stop()
        case .lock: model.lock()
        case .background: model.leave()
        }
        #expect(password.isErased)
        await model.task?.value
        #expect(model.step == .editing && model.failure == nil)
        #expect(await other.finish())
        #expect(await handed.ended.wait())
        // Not taken for an empty password.
        guard case .failure(.unchecked)? = handed.result else { Issue.record("a vault was made"); return }
        #expect(bench.leftovers().isEmpty && bench.created.isEmpty)
    }

    @Test("The password handed over is gone once the key is made")
    func passwordTaken() async throws {
        let bench = try Bench()
        let handed = Handed()
        let model = bench.model(prepare: { request, control in
            handed.start(request.password)
            return await CreateVaultTests.prepareLight(request, control)
        })
        Self.fill(model)
        await Self.encrypted(model)
        #expect(model.step == .choosingPlace)
        #expect(handed.password?.isErased == true)
        model.leave()
        #expect(model.step == .choosingPlace && model.temporaryFile != nil, "the key is made: the app can be left")
    }
}
