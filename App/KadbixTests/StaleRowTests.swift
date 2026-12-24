// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import Kadbix

/// A list that could not be read when the app started is merged with the saved one at the next change, and the row of the open
/// vault takes the saved row's id (`VaultsModel.merge`): everything asked of its row still finds it (review of #275).
@MainActor
@Suite("The open vault's row, after a merge", .timeLimit(.minutes(1)))
struct StaleRowTests {
    /// A.kdbx is in the saved list, which the session cannot read yet.
    @MainActor
    struct Setup {
        let sandbox: VaultsModelTests.Sandbox
        let store = BiometricUnlockTests.FakeStore()
        let session: VaultSession
        let saved: VaultRecord.ID
        let file: URL
        private var list: String { sandbox.store.file.path(percentEncoded: false) }
        var record: VaultRecord? { session.vaults.library.records.first { $0.id == saved } }

        /// `stored`: the password that the saved row has behind biometrics; nil: never asked.
        init(stored: String?) throws {
            sandbox = try VaultsModelTests.Sandbox()
            file = try sandbox.file("A.kdbx")
            let earlier = VaultsModelTests.patient(sandbox.store, biometricStore: store)
            saved = try earlier.recordOpened(file)
            if let stored { try #require(earlier.enableBiometrics(stored, for: saved)) }
            try FileManager.default.setAttributes(
                [.posixPermissions: 0], ofItemAtPath: sandbox.store.file.path(percentEncoded: false))
            session = try BiometricUnlockTests.session(sandbox, store: store)
            try #require(!session.vaults.canSave)
        }

        func makeReadable() throws { try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: list) }

        /// The list can be read again, and a change merges it.
        func merge() throws {
            let before = try #require(session.vaults.library.records.first?.id)
            try makeReadable()
            session.vaults.setSort(.name)
            try #require(before != saved && session.vaults.library.records.map(\.id) == [saved], "the saved row's id won")
        }

        func open() async throws {
            session.picked(file)
            await BiometricUnlockTests.unlock(session, with: "right")
            try #require(session.isOpened)
        }
    }

    @Test("Auto-lock: the vault can be reopened with Face ID, so it locks after 30 s, not 60 s")
    func autoLockDelay() async throws {
        let setup = try Setup(stored: "right")
        try await setup.open()
        try setup.merge()
        try #require(setup.record?.biometrics == .enabled)
        setup.session.scenePhaseChanged(.background, at: AutoLockTests.at(0))
        setup.session.scenePhaseChanged(.active, at: AutoLockTests.at(29))
        #expect(setup.session.isOpened)
        setup.session.scenePhaseChanged(.background, at: AutoLockTests.at(100))
        setup.session.scenePhaseChanged(.active, at: AutoLockTests.at(131))
        #expect(setup.session.unlock.phase == .locked)
    }

    @Test("The app leaves while the vault still opens: also 30 s")
    func autoLockDelayWhileOpening() async throws {
        let setup = try Setup(stored: "right")
        try setup.makeReadable()
        let session = try BiometricUnlockTests.session(setup.sandbox, store: setup.store)
        session.picked(setup.file)
        session.unlock.password = "right"
        session.unlock.unlock()
        try #require(session.unlock.phase == .opening)
        session.scenePhaseChanged(.background, at: AutoLockTests.at(0))
        await session.unlock.openTask?.value
        session.unlockChanged()
        try #require(session.isOpened)
        session.scenePhaseChanged(.active, at: AutoLockTests.at(31))
        #expect(session.unlock.phase == .locked)
    }

    @Test("Merged by the open itself: the typed password replaces the stored one of the saved row")
    func mergedByTheOpen() async throws {
        let setup = try Setup(stored: "old")
        try setup.makeReadable()
        try await setup.open()
        #expect(setup.session.row == setup.saved)
        #expect(setup.store.stored == [setup.saved: "right"])
    }

    @Test("Merged while Face ID is offered: the answer goes to the saved row", arguments: [true, false])
    func offerAnswered(accepts: Bool) async throws {
        let setup = try Setup(stored: nil)
        try await setup.open()
        try #require(setup.session.biometricOffer != nil)
        try setup.merge()
        if accepts { setup.session.acceptBiometricOffer() } else { setup.session.declineBiometricOffer() }
        #expect(setup.store.stored == (accepts ? [setup.saved: "right"] : [:]))
        #expect(setup.record?.biometrics == (accepts ? .enabled : .declined))
    }

    @Test("Merged on the unlock screen: Face ID reads the password of the saved row")
    func unlockAfterMerge() async throws {
        let setup = try Setup(stored: "right")
        try await setup.open()
        setup.session.acceptBiometricOffer()
        setup.session.requestLock()
        setup.session.path = []
        setup.store.nextReadFailure = .cancelled
        await setup.session.open(try #require(setup.session.vaults.library.records.first))
        await setup.session.biometricRead?.value
        try #require(setup.session.unlock.phase == .locked && setup.session.unlock.biometryKind != nil)
        try setup.merge()
        setup.store.nextReadFailure = nil
        setup.session.unlockWithBiometrics()
        await setup.session.biometricRead?.value
        await setup.session.unlock.openTask?.value
        #expect(setup.session.isOpened)
        #expect(setup.session.unlock.biometricNotice == nil)
    }
}
