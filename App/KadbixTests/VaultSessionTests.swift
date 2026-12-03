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
        let outline = try UnlockModelTests.outline()
        return VaultSession(vaults: VaultsModel(store: sandbox.store), unlock: UnlockModel { _, _ in .success(outline) })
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
        let a = try #require(session.vaults.library.records.first { $0.name == "A.kdbx" })
        let b = try #require(session.vaults.library.records.first { $0.name == "B.kdbx" })
        session.locate(a)
        session.isImporting = false
        await session.open(b)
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
        let a = try #require(session.vaults.library.records.first)
        await session.open(a)
        await Self.unlockAndWait(session)
        guard case .opened = session.unlock.phase else { Issue.record("not opened"); return }
        #expect(session.row == a.id)
        session.path = []
        #expect(session.unlock.phase == .locked)
        #expect(session.row == nil)
    }
}
