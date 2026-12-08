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
        let outline = try UnlockModelTests.outline()
        let vaults = VaultsModel(store: sandbox.store, biometricStore: store)
        return VaultSession(vaults: vaults, unlock: UnlockModel { _, credentials in
            credentials.password == password ? .success(outline) : .failure(.wrongPassword)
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
        session.path = []
        await session.open(record)
        await Self.unlock(session, with: "right")
        #expect(session.biometricOffer == nil, "declined: not asked again")
        session.vaults.resetBiometrics(for: record.id)
        session.path = []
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
        session.path = []
        await session.open(try #require(session.vaults.library.records.first))
        #expect(session.unlock.biometryKind == .faceID)
        await session.biometricRead?.value
        await session.unlock.openTask?.value
        guard case .opened = session.unlock.phase else { Issue.record("not opened with Face ID"); return }
        #expect(session.unlock.password.isEmpty, "the stored password never shows in the field")
        #expect(store.reads == 1)

        session.path = []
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
        session.path = []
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
        session.path = []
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

    @Test("A Face ID unlock that fails (password changed elsewhere), then the new password typed: the new one is stored")
    func failedBiometricUnlockThenTyped() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let store = FakeStore()
        let session = try Self.session(sandbox, store: store)
        session.picked(try sandbox.file("A.kdbx"))
        await Self.unlock(session, with: "right")
        session.acceptBiometricOffer()
        let id = try #require(session.vaults.library.records.first?.id)
        try store.save("old", for: id)
        session.path = []
        await session.open(try #require(session.vaults.library.records.first))
        await session.biometricRead?.value
        await session.unlock.openTask?.value
        session.unlockChanged()
        #expect(session.unlock.phase == .failed(.wrongPassword))
        await Self.unlock(session, with: "right")
        #expect(store.stored[id] == "right")
    }

    @Test("A Face ID unlock of the same vault never stores again; an answer for another vault is dropped")
    func biometricUnlockStoresNothingAndLateAnswerDropped() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let store = FakeStore()
        let session = try Self.session(sandbox, store: store)
        session.picked(try sandbox.file("A.kdbx"))
        await Self.unlock(session, with: "right")
        session.acceptBiometricOffer()
        let id = try #require(session.vaults.library.records.first?.id)
        session.path = []
        await session.open(try #require(session.vaults.library.records.first))
        await session.biometricRead?.value
        await session.unlock.openTask?.value
        try store.save("marker", for: id)
        session.unlockChanged()
        #expect(store.stored[id] == "marker", "unlocked with Face ID: the stored password is not rewritten")

        // The late answer: a second store whose read waits for a gate, released once another vault is on screen.
        let gate = KeyFileLookupTests.Gate()
        let gated = FakeStore(readGate: gate)
        try gated.save("right", for: id)
        let late = VaultSession(
            vaults: VaultsModel(store: sandbox.store, biometricStore: gated),
            unlock: UnlockModel { [outline = try UnlockModelTests.outline()] _, credentials in
                credentials.password == "right" ? .success(outline) : .failure(.wrongPassword)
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
        let store = FakeStore()
        let session = try Self.session(sandbox, store: store)
        session.picked(try sandbox.file("A.kdbx"))
        await Self.unlock(session, with: "right")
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
        let store = FakeStore()
        let session = try Self.session(sandbox, store: store)
        let fileX = try sandbox.file("X.kdbx")
        let fileY = try sandbox.file("Y.kdbx")
        session.picked(fileX)
        await Self.unlock(session, with: "right")
        session.acceptBiometricOffer()
        let rowB = try #require(session.vaults.library.records.first { $0.name == "X.kdbx" })
        session.path = []
        session.openNew()
        session.picked(fileY)
        await Self.unlock(session, with: "right")
        session.declineBiometricOffer()
        let rowA = try #require(session.vaults.library.records.first { $0.name == "Y.kdbx" })
        // "Locate…" row A onto file X: row B merges into row A.
        session.path = []
        session.locate(rowA)
        session.picked(fileX)
        await Self.unlock(session, with: "right")
        #expect(session.vaults.library.records.count == 1)
        #expect(store.stored[rowB.id] == nil, "no orphaned Keychain item")
        #expect(session.vaults.library.records.first?.biometrics == .declined, "the refusal is kept")
    }

    @Test("A refusal survives a merge: the surviving row was never asked, the merged-away row had said no")
    func mergedRowKeepsRefusal() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let store = FakeStore()
        let session = try Self.session(sandbox, store: store)
        let fileX = try sandbox.file("X.kdbx")
        session.picked(fileX)
        await Self.unlock(session, with: "right")
        session.declineBiometricOffer()
        let rowB = try #require(session.vaults.library.records.first)
        let rowA = try session.vaults.recordOpened(sandbox.file("Y.kdbx"))
        #expect(session.vaults.library.records.first { $0.id == rowA }?.biometrics == nil)
        session.path = []
        session.locate(try #require(session.vaults.library.records.first { $0.id == rowA }))
        session.picked(fileX)
        await Self.unlock(session, with: "right")
        #expect(session.vaults.library.records.map(\.id) == [rowA], "row B merged into row A")
        #expect(session.vaults.library.records.first?.biometrics == .declined, "not asked again: B had said no")
        #expect(session.biometricOffer == nil)
        _ = rowB
    }

    @Test("A Face ID unlock waits for the remembered key file, then opens with it")
    func faceIDWaitsForKeyFile() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let store = FakeStore()
        let gate = KeyFileLookupTests.Gate()
        let outline = try UnlockModelTests.outline()
        let keys = KeyFileUnlockTests.KeyProbe()
        let gatedBookmark = Box()
        // Only the key file's resolution waits for the gate; the vault's own bookmark resolves at once.
        let vaults = VaultsModel(store: sandbox.store, resolver: { bookmark in
            if bookmark == gatedBookmark.value { await gate.wait() }
            return await VaultProbe.resolve(bookmark)
        }, biometricStore: store)
        let session = VaultSession(vaults: vaults, unlock: UnlockModel { _, credentials in
            keys.record(credentials.keyFile)
            return credentials.password == "right" && credentials.keyFile != nil ? .success(outline) : .failure(.wrongPassword)
        })
        session.picked(try sandbox.file("A.kdbx"))
        session.chooseKeyFile()
        session.picked(try sandbox.file("a.key", bytes: 32))
        await Self.unlock(session, with: "right")
        session.acceptBiometricOffer()
        gatedBookmark.value = session.vaults.library.records.first?.keyFileBookmark
        session.path = []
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
        let store = FakeStore()
        let first = VaultsModel(store: sandbox.store, biometricStore: store)
        let kept = try first.recordOpened(sandbox.file("A.kdbx"))
        try store.save("kept", for: kept)
        try store.save("orphan", for: UUID())
        _ = VaultsModel(store: sandbox.store, biometricStore: store)
        #expect(store.stored.keys.sorted { $0.uuidString < $1.uuidString } == [kept])
    }

    @Test("Biometry unavailable now: the screen says why")
    func unavailableNotice() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let store = FakeStore()
        let session = try Self.session(sandbox, store: store)
        session.picked(try sandbox.file("A.kdbx"))
        await Self.unlock(session, with: "right")
        session.acceptBiometricOffer()
        session.path = []
        store.nextReadFailure = .unavailable
        await session.open(try #require(session.vaults.library.records.first))
        await session.biometricRead?.value
        #expect(session.unlock.biometricNotice == .unavailable)
        #expect(session.unlock.phase == .locked)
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
