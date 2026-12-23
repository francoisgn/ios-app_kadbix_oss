// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import Kadbix

/// LOT-023 part 3 (#32; docs/DECISIONS.md security.biometrics): after the first unlock with a password, Face ID /
/// Touch ID is offered once; accepted → the password goes to the Keychain behind biometrics; declined → nothing is
/// stored and the user can opt in later; a tap on the row then unlocks with biometrics.
@MainActor
@Suite("Biometric unlock", .timeLimit(.minutes(1)))
struct BiometricUnlockTests {
    /// A Keychain stand-in: what is stored, and the answer the next read gives.
    final class FakeStore: BiometricStore, @unchecked Sendable {
        private let lock = NSLock()
        private var items: [UUID: String] = [:]
        private var _kind: BiometryKind? = .faceID
        private var _nextRead: BiometricReadError?
        private var _reads = 0
        /// When set, each read waits for the gate before answering (to land the answer at a chosen moment).
        let readGate: KeyFileLookupTests.Gate?

        init(readGate: KeyFileLookupTests.Gate? = nil) {
            self.readGate = readGate
        }

        var kind: BiometryKind? {
            get { lock.withLock { _kind } }
            set { lock.withLock { _kind = newValue } }
        }
        var nextReadFailure: BiometricReadError? {
            get { lock.withLock { _nextRead } }
            set { lock.withLock { _nextRead = newValue } }
        }
        var stored: [UUID: String] { lock.withLock { items } }
        var reads: Int { lock.withLock { _reads } }

        func availableKind() -> BiometryKind? { kind }
        func save(_ password: String, for vault: UUID) throws { lock.withLock { items[vault] = password } }
        func delete(for vault: UUID) { _ = lock.withLock { items.removeValue(forKey: vault) } }
        func storedVaults() -> [UUID] { lock.withLock { Array(items.keys) } }
        func read(for vault: UUID, reason: String) async -> Result<String, BiometricReadError> {
            await readGate?.wait()
            return lock.withLock {
                _reads += 1
                if let failure = _nextRead { return .failure(failure) }
                guard let password = items[vault] else { return .failure(.invalidated) }
                return .success(password)
            }
        }
    }

    /// A session whose opener accepts only `password`, with a fake biometric store.
    static func session(_ sandbox: VaultsModelTests.Sandbox, store: FakeStore, password: String = "right")
        throws -> VaultSession {
        let database = try UnlockModelTests.database()
        let vaults = VaultsModelTests.patient(sandbox.store, biometricStore: store)
        return VaultSession(vaults: vaults, unlock: UnlockModel { _, credentials in
            credentials.password == password ? .success(.inMemory(database)) : .failure(.wrongPassword)
        })
    }

    static func unlock(_ session: VaultSession, with password: String) async {
        session.unlock.password = password
        await VaultSessionTests.unlockAndWait(session)
    }

    @Test("First unlock with a password offers Face ID once; accepted, the password is stored and the row enabled")
    func offerAccepted() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let store = FakeStore()
        let session = try Self.session(sandbox, store: store)
        session.picked(try sandbox.file("A.kdbx"))
        await Self.unlock(session, with: "right")
        let offer = try #require(session.biometricOffer)
        #expect(offer.kind == .faceID)
        #expect(store.stored.isEmpty, "nothing stored before the user says yes")
        session.acceptBiometricOffer()
        #expect(session.biometricOffer == nil)
        #expect(store.stored[offer.row] == "right")
        #expect(session.vaults.library.records.first?.biometrics == .enabled)
    }

    @Test("Declined: nothing stored, never offered again; opting in later from My Vaults offers it after the next unlock")
    func offerDeclined() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let store = FakeStore()
        let session = try Self.session(sandbox, store: store)
        let file = try sandbox.file("A.kdbx")
        session.picked(file)
        await Self.unlock(session, with: "right")
        session.declineBiometricOffer()
        #expect(store.stored.isEmpty)
        let record = try #require(session.vaults.library.records.first)
        #expect(record.biometrics == .declined)
        VaultSessionTests.lockAndLeave(session)
        await session.open(record)
        await Self.unlock(session, with: "right")
        #expect(session.biometricOffer == nil, "declined: not asked again")
        session.vaults.resetBiometrics(for: record.id)
        VaultSessionTests.lockAndLeave(session)
        await session.open(try #require(session.vaults.library.records.first))
        await Self.unlock(session, with: "right")
        #expect(session.biometricOffer != nil, "opted in: asked after the next unlock")
    }

    @Test("Nothing is offered without biometry, without a password, or when the offer is left unanswered")
    func noOffer() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let store = FakeStore()
        store.kind = nil
        let session = try Self.session(sandbox, store: store)
        session.picked(try sandbox.file("A.kdbx"))
        await Self.unlock(session, with: "right")
        #expect(session.biometricOffer == nil, "no biometry enrolled")

        store.kind = .touchID
        let empty = try Self.session(VaultsModelTests.Sandbox(), store: store, password: "")
        empty.picked(try sandbox.file("B.kdbx"))
        await Self.unlock(empty, with: "")
        #expect(empty.biometricOffer == nil, "a vault opened without a password has nothing to store")

        let leaving = try Self.session(VaultsModelTests.Sandbox(), store: store)
        leaving.picked(try sandbox.file("C.kdbx"))
        await Self.unlock(leaving, with: "right")
        #expect(leaving.biometricOffer != nil)
        leaving.path = []
        #expect(leaving.biometricOffer == nil)
        #expect(store.stored.isEmpty, "left unanswered: nothing stored")
        #expect(leaving.vaults.library.records.first?.biometrics == nil, "asked again next time")
    }

    @Test("A tap on an enabled vault unlocks with Face ID; cancelled, the password field stays")
    func unlockWithFaceID() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let store = FakeStore()
        let session = try Self.session(sandbox, store: store)
        session.picked(try sandbox.file("A.kdbx"))
        await Self.unlock(session, with: "right")
        session.acceptBiometricOffer()
        VaultSessionTests.lockAndLeave(session)
        await session.open(try #require(session.vaults.library.records.first))
        #expect(session.unlock.biometryKind == .faceID)
        await session.biometricRead?.value
        await session.unlock.openTask?.value
        guard case .opened = session.unlock.phase else { Issue.record("not opened with Face ID"); return }
        #expect(session.unlock.password.isEmpty, "the stored password never shows in the field")
        #expect(store.reads == 1)

        VaultSessionTests.lockAndLeave(session)
        store.nextReadFailure = .cancelled
        await session.open(try #require(session.vaults.library.records.first))
        await session.biometricRead?.value
        #expect(session.unlock.phase == .locked)
        #expect(session.unlock.biometryKind == .faceID, "the button stays to try again")
    }

    @Test("Biometrics re-enrolled (item gone): the screen says so, the row is asked about again after the next unlock")
    func invalidated() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let store = FakeStore()
        let session = try Self.session(sandbox, store: store)
        session.picked(try sandbox.file("A.kdbx"))
        await Self.unlock(session, with: "right")
        session.acceptBiometricOffer()
        VaultSessionTests.lockAndLeave(session)
        store.nextReadFailure = .invalidated
        await session.open(try #require(session.vaults.library.records.first))
        await session.biometricRead?.value
        #expect(session.unlock.biometricNotice == .reset)
        #expect(session.unlock.biometryKind == nil)
        #expect(session.vaults.library.records.first?.biometrics == nil)
        store.nextReadFailure = nil
        await Self.unlock(session, with: "right")
        #expect(session.biometricOffer != nil)
    }

    @Test("A typed password that opens an enabled vault replaces the stored one (changed elsewhere)")
    func resync() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let store = FakeStore()
        let session = try Self.session(sandbox, store: store)
        session.picked(try sandbox.file("A.kdbx"))
        await Self.unlock(session, with: "right")
        session.acceptBiometricOffer()
        let id = try #require(session.vaults.library.records.first?.id)
        try store.save("old", for: id)
        VaultSessionTests.lockAndLeave(session)
        store.nextReadFailure = .cancelled
        await session.open(try #require(session.vaults.library.records.first))
        await session.biometricRead?.value
        await Self.unlock(session, with: "right")
        #expect(store.stored[id] == "right")
    }

    @Test("Opting out and removing a vault delete its stored password")
    func optOutAndRemove() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let store = FakeStore()
        let session = try Self.session(sandbox, store: store)
        session.picked(try sandbox.file("A.kdbx"))
        await Self.unlock(session, with: "right")
        session.acceptBiometricOffer()
        let id = try #require(session.vaults.library.records.first?.id)
        session.vaults.declineBiometrics(for: id)
        #expect(store.stored[id] == nil)
        #expect(session.vaults.library.records.first?.biometrics == .declined)
        try store.save("right", for: id)
        session.vaults.remove(id)
        #expect(store.stored[id] == nil)
    }

    @Test("Persistence: the choice round-trips; a missing or unknown value reads as not asked")
    func persistence() throws {
        var library = VaultLibraryTests.library()
        let id = try #require(library.records.first?.id)
        library.setBiometrics(.declined, for: id)
        let decoded = try VaultLibraryStore.decode(VaultLibraryStore.encode(library))
        #expect(decoded.records.first { $0.id == id }?.biometrics == .declined)
        let json = try #require(String(data: try VaultLibraryStore.encode(library), encoding: .utf8))
            .replacingOccurrences(of: "\"declined\"", with: "\"someday\"")
        #expect(try VaultLibraryStore.decode(Data(json.utf8)).records.first { $0.id == id }?.biometrics == nil)
    }

    /// A value shared with a resolver closure.
    final class Box: @unchecked Sendable {
        private let lock = NSLock()
        private var _value: Data?
        var value: Data? {
            get { lock.withLock { _value } }
            set { lock.withLock { _value = newValue } }
        }
    }
}
