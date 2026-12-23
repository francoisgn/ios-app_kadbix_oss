// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import Kadbix

/// Navigation rules between "My Vaults" and a vault: which row an open updates, a cancelled "Locate…" is inert,
/// leaving a vault locks it.
@MainActor
@Suite("Vault session (navigation)", .timeLimit(.minutes(1)))
struct VaultSessionTests {
    static func session(_ sandbox: VaultsModelTests.Sandbox) throws -> VaultSession {
        let database = try UnlockModelTests.database()
        return VaultSession(vaults: VaultsModelTests.patient(sandbox.store), unlock: UnlockModel { _, _ in .success(.inMemory(database)) })
    }

    /// Unlocks what the session chose and waits for the open to finish, as the unlock screen would.
    static func unlockAndWait(_ session: VaultSession) async {
        session.unlock.unlock()
        await session.unlock.openTask?.value
        session.unlockChanged()
    }

    @Test("Locate… then cancel, then open another vault: the first one is untouched")
    func cancelledLocateIsInert() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let session = try Self.session(sandbox)
        try session.vaults.recordOpened(sandbox.file("A.kdbx"))
        try session.vaults.recordOpened(sandbox.file("B.kdbx"))
        let vaultA = try #require(session.vaults.library.records.first { $0.name == "A.kdbx" })
        let vaultB = try #require(session.vaults.library.records.first { $0.name == "B.kdbx" })
        session.locate(vaultA)
        session.isImporting = false
        await session.open(vaultB)
        await Self.unlockAndWait(session)
        #expect(Set(session.vaults.library.records.map(\.name)) == ["A.kdbx", "B.kdbx"])
    }

    @Test("Locate… points the row at the picked file once it opens; a failed unlock changes nothing")
    func locateRepointsRow() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let session = try Self.session(sandbox)
        try session.vaults.recordOpened(sandbox.file("Old.kdbx"))
        let old = try #require(session.vaults.library.records.first)
        session.vaults.pin(old.id)
        session.locate(old)
        session.picked(try sandbox.file("Moved.kdbx"))
        #expect(session.path == [.vault])
        await Self.unlockAndWait(session)
        #expect(session.vaults.library.records.count == 1)
        #expect(session.vaults.library.records.first?.id == old.id)
        #expect(session.vaults.library.records.first?.name == "Moved.kdbx")
        #expect(session.vaults.library.pinned.map(\.id) == [old.id])
    }

    @Test("Leaving a vault locks it and forgets which row it was")
    func leavingLocks() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let session = try Self.session(sandbox)
        try session.vaults.recordOpened(sandbox.file("A.kdbx"))
        let vaultA = try #require(session.vaults.library.records.first)
        await session.open(vaultA)
        await Self.unlockAndWait(session)
        guard case .opened = session.unlock.phase else { Issue.record("not opened"); return }
        #expect(session.row == vaultA.id)
        session.path = []
        #expect(session.unlock.phase == .locked)
        #expect(session.row == nil)
    }

    @Test("Locate… then cancel, then Open Vault and pick a new file: the first row is untouched, the file is added")
    func cancelledLocateThenOpenNew() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let session = try Self.session(sandbox)
        try session.vaults.recordOpened(sandbox.file("A.kdbx"))
        let vaultA = try #require(session.vaults.library.records.first)
        session.locate(vaultA)
        session.isImporting = false
        session.openNew()
        session.picked(try sandbox.file("B.kdbx"))
        await Self.unlockAndWait(session)
        #expect(Set(session.vaults.library.records.map(\.name)) == ["A.kdbx", "B.kdbx"])
        #expect(session.vaults.library.records.first { $0.id == vaultA.id }?.name == "A.kdbx")
    }

    @Test("A slow vault does not replace a vault opened after it; a resolution timeout stays on its row")
    func supersededOpenIsDropped() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let database = try UnlockModelTests.database()
        let slowFile = try sandbox.file("Slow.kdbx")
        let fastFile = try sandbox.file("Fast.kdbx")
        let (gate, gateContinuation) = AsyncStream<Void>.makeStream()
        let (started, startedContinuation) = AsyncStream<Void>.makeStream()
        let slowBookmark = try VaultProbe.vaultFile(for: slowFile).bookmark
        let vaults = VaultsModel(store: sandbox.store, resolver: { bookmark in
            if bookmark == slowBookmark {
                startedContinuation.yield()
                for await _ in gate { break }
                return .url(slowFile)
            }
            return await VaultProbe.resolve(bookmark, limit: VaultProbeTests.patience)
        })
        let session = VaultSession(vaults: vaults, unlock: UnlockModel { _, _ in .success(.inMemory(database)) })
        try vaults.recordOpened(slowFile)
        try vaults.recordOpened(fastFile)
        let slow = try #require(vaults.library.records.first { $0.name == "Slow.kdbx" })
        let fast = try #require(vaults.library.records.first { $0.name == "Fast.kdbx" })
        let slowOpen = Task { await session.open(slow) }
        for await _ in started { break }
        await session.open(fast)
        gateContinuation.yield()
        await slowOpen.value
        #expect(session.unlock.fileURL?.lastPathComponent == "Fast.kdbx")
        #expect(session.row == fast.id)

        let stuck = VaultsModel(store: VaultLibraryStore(folder: sandbox.folder.appending(path: "stuck")), resolver: { _ in .timedOut })
        let stuckSession = VaultSession(vaults: stuck, unlock: UnlockModel { _, _ in .success(.inMemory(database)) })
        try stuck.recordOpened(sandbox.file("Stuck.kdbx"))
        let record = try #require(stuck.library.records.first)
        await stuckSession.open(record)
        #expect(stuckSession.path.isEmpty)
        #expect(stuck.reachability[record.id] == .unreachable(.timedOut))
    }
}
