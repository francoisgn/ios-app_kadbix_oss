// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import Kadbix

/// LOT-023 part 3, review round 1 of PR #121: a failed Face ID unlock, the offer and a lock, merged rows, the launch
/// sweep, Face ID waiting for the key file, the unavailable notice. Helpers: `BiometricUnlockTests`.
@MainActor
@Suite("Biometric unlock, edge cases", .timeLimit(.minutes(1)))
struct BiometricEdgeCaseTests {
    @Test("A Face ID unlock that fails (password changed elsewhere), then the new password typed: the new one is stored")
    func failedBiometricUnlockThenTyped() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let store = BiometricUnlockTests.FakeStore()
        let session = try BiometricUnlockTests.session(sandbox, store: store)
        session.picked(try sandbox.file("A.kdbx"))
        await BiometricUnlockTests.unlock(session, with: "right")
        session.acceptBiometricOffer()
        let id = try #require(session.vaults.library.records.first?.id)
        try store.save("old", for: id)
        VaultSessionTests.lockAndLeave(session)
        await session.open(try #require(session.vaults.library.records.first))
        await session.biometricRead?.value
        await session.unlock.openTask?.value
        session.unlockChanged()
        #expect(session.unlock.phase == .failed(.wrongPassword))
        await BiometricUnlockTests.unlock(session, with: "right")
        #expect(store.stored[id] == "right")
    }

    @Test("A Face ID unlock of the same vault never stores again; an answer for another vault is dropped")
    func biometricUnlockStoresNothingAndLateAnswerDropped() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let store = BiometricUnlockTests.FakeStore()
        let session = try BiometricUnlockTests.session(sandbox, store: store)
        session.picked(try sandbox.file("A.kdbx"))
        await BiometricUnlockTests.unlock(session, with: "right")
        session.acceptBiometricOffer()
        let id = try #require(session.vaults.library.records.first?.id)
        VaultSessionTests.lockAndLeave(session)
        await session.open(try #require(session.vaults.library.records.first))
        await session.biometricRead?.value
        await session.unlock.openTask?.value
        try store.save("marker", for: id)
        session.unlockChanged()
        #expect(store.stored[id] == "marker", "unlocked with Face ID: the stored password is not rewritten")

        // The late answer: a second store whose read waits for a gate, released once another vault is on screen.
        let gate = KeyFileLookupTests.Gate()
        let gated = BiometricUnlockTests.FakeStore(readGate: gate)
        try gated.save("right", for: id)
        let late = VaultSession(
            vaults: VaultsModelTests.patient(sandbox.store, biometricStore: gated),
            unlock: UnlockModel { [database = try UnlockModelTests.database()] _, credentials in
                credentials.password == "right" ? .success(.inMemory(database)) : .failure(.wrongPassword)
            })
        await late.open(try #require(late.vaults.library.records.first))
        let pending = late.biometricRead
        late.path = []
        late.openNew()
        let other = try sandbox.file("B.kdbx")
        late.picked(other)
        gate.release()
        await pending?.value
        #expect(late.unlock.fileURL == other)
        #expect(late.unlock.phase == .locked, "the late Face ID answer did not unlock another vault")
    }

    @Test("A lock while the offer is up drops it: nothing stored, asked again next time")
    func offerDroppedOnLock() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let store = BiometricUnlockTests.FakeStore()
        let session = try BiometricUnlockTests.session(sandbox, store: store)
        session.picked(try sandbox.file("A.kdbx"))
        await BiometricUnlockTests.unlock(session, with: "right")
        #expect(session.biometricOffer != nil)
        session.deviceLocked()
        #expect(session.biometricOffer == nil)
        session.acceptBiometricOffer()
        #expect(store.stored.isEmpty)
        #expect(session.vaults.library.records.first?.biometrics == nil)
    }

    @Test("Rows merged away lose their stored password; a refusal moves to the surviving row")
    func mergedRows() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let store = BiometricUnlockTests.FakeStore()
        let session = try BiometricUnlockTests.session(sandbox, store: store)
        let fileX = try sandbox.file("X.kdbx")
        let fileY = try sandbox.file("Y.kdbx")
        session.picked(fileX)
        await BiometricUnlockTests.unlock(session, with: "right")
        session.acceptBiometricOffer()
        let rowB = try #require(session.vaults.library.records.first { $0.name == "X.kdbx" })
        VaultSessionTests.lockAndLeave(session)
        session.openNew()
        session.picked(fileY)
        await BiometricUnlockTests.unlock(session, with: "right")
        session.declineBiometricOffer()
        let rowA = try #require(session.vaults.library.records.first { $0.name == "Y.kdbx" })
        // "Locate…" row A onto file X: row B merges into row A.
        VaultSessionTests.lockAndLeave(session)
        session.locate(rowA)
        session.picked(fileX)
        await BiometricUnlockTests.unlock(session, with: "right")
        #expect(session.vaults.library.records.count == 1)
        #expect(store.stored[rowB.id] == nil, "no orphaned Keychain item")
        #expect(session.vaults.library.records.first?.biometrics == .declined, "the refusal is kept")
    }

    @Test("A refusal survives a merge: the surviving row was never asked, the merged-away row had said no")
    func mergedRowKeepsRefusal() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let store = BiometricUnlockTests.FakeStore()
        let session = try BiometricUnlockTests.session(sandbox, store: store)
        let fileX = try sandbox.file("X.kdbx")
        session.picked(fileX)
        await BiometricUnlockTests.unlock(session, with: "right")
        session.declineBiometricOffer()
        let rowB = try #require(session.vaults.library.records.first)
        let rowA = try session.vaults.recordOpened(sandbox.file("Y.kdbx"))
        #expect(session.vaults.library.records.first { $0.id == rowA }?.biometrics == nil)
        VaultSessionTests.lockAndLeave(session)
        session.locate(try #require(session.vaults.library.records.first { $0.id == rowA }))
        session.picked(fileX)
        await BiometricUnlockTests.unlock(session, with: "right")
        #expect(session.vaults.library.records.map(\.id) == [rowA], "row B merged into row A")
        #expect(session.vaults.library.records.first?.biometrics == .declined, "not asked again: B had said no")
        #expect(session.biometricOffer == nil)
        _ = rowB
    }

    @Test("A Face ID unlock waits for the remembered key file, then opens with it")
    func faceIDWaitsForKeyFile() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let store = BiometricUnlockTests.FakeStore()
        let gate = KeyFileLookupTests.Gate()
        let database = try UnlockModelTests.database()
        let keys = KeyFileUnlockTests.KeyProbe()
        let gatedBookmark = BiometricUnlockTests.Box()
        // Only the key file's resolution waits for the gate; the vault's own bookmark resolves at once.
        let vaults = VaultsModel(store: sandbox.store, resolver: { bookmark in
            if bookmark == gatedBookmark.value { await gate.wait() }
            return await VaultProbe.resolve(bookmark, limit: VaultProbeTests.patience)
        }, biometricStore: store, service: VaultsModelTests.patientService)
        let session = VaultSession(vaults: vaults, unlock: UnlockModel { _, credentials in
            keys.record(credentials.keyFile)
            return credentials.password == "right" && credentials.keyFile != nil ? .success(.inMemory(database)) : .failure(.wrongPassword)
        })
        session.picked(try sandbox.file("A.kdbx"))
        session.chooseKeyFile()
        session.picked(try sandbox.file("a.key", bytes: 32))
        await BiometricUnlockTests.unlock(session, with: "right")
        session.acceptBiometricOffer()
        gatedBookmark.value = session.vaults.library.records.first?.keyFileBookmark
        VaultSessionTests.lockAndLeave(session)
        await session.open(try #require(session.vaults.library.records.first))
        // Face ID answered at once (fake store); the key file is still resolving: nothing may run yet.
        try await Task.sleep(for: .milliseconds(200))
        #expect(session.unlock.phase == .locked, "waits for the key file")
        gate.release()
        await session.keyFileLookup?.value
        await session.biometricRead?.value
        await session.unlock.openTask?.value
        guard case .opened = session.unlock.phase else { Issue.record("not opened with the key file"); return }
        #expect(keys.urls.last??.lastPathComponent == "a.key")
    }

    @Test("At launch, stored passwords whose row is gone are removed")
    func sweep() throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let store = BiometricUnlockTests.FakeStore()
        let first = VaultsModelTests.patient(sandbox.store, biometricStore: store)
        let kept = try first.recordOpened(sandbox.file("A.kdbx"))
        try store.save("kept", for: kept)
        try store.save("orphan", for: UUID())
        _ = VaultsModelTests.patient(sandbox.store, biometricStore: store)
        #expect(store.stored.keys.sorted { $0.uuidString < $1.uuidString } == [kept])
    }

    @Test("Biometry unavailable now: the screen says why")
    func unavailableNotice() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let store = BiometricUnlockTests.FakeStore()
        let session = try BiometricUnlockTests.session(sandbox, store: store)
        session.picked(try sandbox.file("A.kdbx"))
        await BiometricUnlockTests.unlock(session, with: "right")
        session.acceptBiometricOffer()
        VaultSessionTests.lockAndLeave(session)
        store.nextReadFailure = .unavailable
        await session.open(try #require(session.vaults.library.records.first))
        await session.biometricRead?.value
        #expect(session.unlock.biometricNotice == .unavailable)
        #expect(session.unlock.phase == .locked)
    }

    @Test("Enabled vault, biometry unavailable when it is opened: no button, and the screen says why")
    func unavailableWhenOpened() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let store = BiometricUnlockTests.FakeStore()
        let session = try BiometricUnlockTests.session(sandbox, store: store)
        session.picked(try sandbox.file("A.kdbx"))
        await BiometricUnlockTests.unlock(session, with: "right")
        session.acceptBiometricOffer()
        VaultSessionTests.lockAndLeave(session)
        store.kind = nil
        await session.open(try #require(session.vaults.library.records.first))
        #expect(session.unlock.biometryKind == nil)
        #expect(session.unlock.biometricNotice == .unavailable)
    }

    @Test("A Face ID answer that lands after the vault was opened by typing does not unlock it again")
    func lateAnswerAfterTypedUnlock() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let gate = KeyFileLookupTests.Gate()
        let store = BiometricUnlockTests.FakeStore(readGate: gate)
        let session = try BiometricUnlockTests.session(sandbox, store: store)
        session.picked(try sandbox.file("A.kdbx"))
        session.unlock.password = "right"
        await VaultSessionTests.unlockAndWait(session)
        session.acceptBiometricOffer()
        VaultSessionTests.lockAndLeave(session)
        await session.open(try #require(session.vaults.library.records.first))
        let pending = session.biometricRead
        await BiometricUnlockTests.unlock(session, with: "right")
        guard case .opened = session.unlock.phase else { Issue.record("not opened by typing"); return }
        gate.release()
        await pending?.value
        guard case .opened = session.unlock.phase else { Issue.record("the late answer re-ran the unlock"); return }
    }

    @Test("Rows replaced when the unreadable list reads again: their stored passwords are deleted")
    func savedMergeDeletesItems() throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let store = BiometricUnlockTests.FakeStore()
        let first = VaultsModelTests.patient(sandbox.store, biometricStore: store)
        try first.recordOpened(sandbox.file("Kept.kdbx"))
        let path = sandbox.store.file.path(percentEncoded: false)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: path)
        let blocked = VaultsModelTests.patient(sandbox.store, biometricStore: store)
        let memoryID = try blocked.recordOpened(sandbox.file("Kept.kdbx"))
        #expect(blocked.enableBiometrics("pw", for: memoryID))
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: path)
        blocked.setSort(.name)
        #expect(blocked.canSave)
        #expect(blocked.library.records.first?.id != memoryID, "the saved row's id won")
        #expect(store.stored[memoryID] == nil, "the item keyed by the replaced id is gone")
    }
}
