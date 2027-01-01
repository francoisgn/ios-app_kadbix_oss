// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import Kadbix

/// A session with A.kdbx open on screen and B.kdbx listed.
@MainActor
struct VaultBackFixture {
    let sandbox: VaultsModelTests.Sandbox
    let session: VaultSession
    let vaultA: VaultRecord
    let vaultB: VaultRecord

    init() async throws {
        sandbox = try VaultsModelTests.Sandbox()
        session = try VaultSessionTests.session(sandbox)
        try session.vaults.recordOpened(sandbox.file("A.kdbx"))
        try session.vaults.recordOpened(sandbox.file("B.kdbx"))
        vaultA = try #require(session.vaults.library.records.first { $0.name == "A.kdbx" })
        vaultB = try #require(session.vaults.library.records.first { $0.name == "B.kdbx" })
        await session.open(vaultA)
        await VaultSessionTests.unlockAndWait(session)
        try #require(isOpened)
    }

    var isOpened: Bool {
        if case .opened = session.unlock.phase { return true }
        return false
    }

    /// An edit in memory, not saved to the file: the root group's new name.
    func edit() throws {
        let root = try EntryEditorTests.outline(session.unlock).id
        var group = try #require(session.unlock.group(root))
        group.name = "Edited"
        try session.unlock.update(group)
        try #require(session.unlock.hasUnsavedChanges)
    }

    /// The unsaved edit is still there, on screen, and the user was told why.
    func expectKept(_ route: Comment) throws {
        #expect(isOpened, route)
        #expect(session.unlock.hasUnsavedChanges, route)
        #expect(session.unlock.fileURL?.lastPathComponent == "A.kdbx", route)
        #expect(session.path == [.vault], route)
        #expect(session.leaveRefused, route)
    }
}

/// docs/DECISIONS.md `ui.vault_back` (#253): back at the vault's root leaves it unlocked, its row reopens it without a
/// password, Lock is the only lock by hand, one unlocked vault at a time, and nothing drops unsaved edits silently.
@MainActor
@Suite("Back at the vault's root (ui.vault_back)", .timeLimit(.minutes(1)))
struct VaultBackTests {
    @Test("Back keeps the vault unlocked, on its row; a tap on the row reopens it without unlocking again")
    func backKeepsUnlocked() async throws {
        let fixture = try await VaultBackFixture()
        let session = fixture.session
        session.path = []
        #expect(fixture.isOpened)
        #expect(session.unlockedRow == fixture.vaultA.id)
        #expect(!session.leaveRefused)
        let opens = session.unlock.opens
        await session.open(fixture.vaultA)
        #expect(session.path == [.vault])
        #expect(fixture.isOpened, "no password asked")
        #expect(session.unlock.opens == opens, "the same open vault, not a new open")
    }

    @Test("The unlocked row reopens even when its file is out of reach: the vault is in memory")
    func reopensWithoutTheFile() async throws {
        let fixture = try await VaultBackFixture()
        fixture.session.path = []
        try FileManager.default.removeItem(at: fixture.sandbox.file("A.kdbx"))
        await fixture.session.vaults.check(fixture.vaultA.id)
        await fixture.session.open(fixture.vaultA)
        #expect(fixture.session.path == [.vault])
        #expect(fixture.isOpened)
        #expect(!fixture.session.isImporting, "not \"Locate…\"")
        // The other row, out of reach and locked, does go to "Locate…".
        try FileManager.default.removeItem(at: fixture.sandbox.file("B.kdbx"))
        await fixture.session.vaults.check(fixture.vaultB.id)
        // Its row says so: that decides, even when the bookmark would resolve again.
        _ = try fixture.sandbox.file("B.kdbx")
        fixture.session.path = []
        await fixture.session.open(fixture.vaultB)
        #expect(fixture.session.isImporting)
        #expect(fixture.isOpened, "nothing picked yet")
    }

    @Test("Back from the unlock screen, or while it opens, forgets the vault: nothing opens behind My Vaults")
    func backWhileLocked() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let session = try VaultSessionTests.session(sandbox)
        session.picked(try sandbox.file("A.kdbx"))
        session.unlock.password = "typed"
        session.path = []
        #expect(session.unlock.password.isEmpty)
        session.picked(try sandbox.file("A.kdbx"))
        session.unlock.unlock()
        let opening = session.unlock.openTask
        session.path = []
        await opening?.value
        #expect(session.unlock.phase == .locked)
        #expect(session.row == nil)
        #expect(session.unlockedRow == nil)
    }

    @Test("A vault My Vaults cannot list is locked on back: an unlocked vault always has its row")
    func backWithoutRowLocks() async throws {
        let fixture = try await VaultBackFixture()
        fixture.session.vaults.remove(fixture.vaultA.id)
        fixture.session.path = []
        #expect(fixture.session.unlock.phase == .locked)
    }

    @Test("Lock, from the vault or from its row, locks at once when everything is saved")
    func lockLocks() async throws {
        let fixture = try await VaultBackFixture()
        let session = fixture.session
        session.path = []
        session.requestLock()
        #expect(session.unlock.phase == .locked)
        #expect(session.unlockedRow == nil)
        #expect(session.path.isEmpty, "locked from the list: the list stays")
        #expect(session.row == nil, "no vault is on screen or unlocked")
        await session.open(fixture.vaultA)
        #expect(session.unlock.phase == .locked, "the password is asked again")
        await VaultSessionTests.unlockAndWait(session)
        session.requestLock()
        #expect(session.unlock.phase == .locked)
        #expect(session.path == [.vault], "locked from the vault: its unlock screen")
    }

    @Test("Lock with unsaved changes asks first; Discard Changes and Lock locks")
    func lockAsks() async throws {
        let fixture = try await VaultBackFixture()
        try fixture.edit()
        fixture.session.requestLock()
        #expect(fixture.session.confirmingLock)
        #expect(fixture.isOpened)
        #expect(fixture.session.unlock.hasUnsavedChanges)
        fixture.session.discardAndLock()
        #expect(!fixture.session.confirmingLock)
        #expect(fixture.session.unlock.phase == .locked)
    }

    @Test("Unsaved changes: back is refused with the reason, from the root and from an entry's back menu")
    func backRefused() async throws {
        let fixture = try await VaultBackFixture()
        #expect(!fixture.session.blocksLeaving)
        try fixture.edit()
        #expect(fixture.session.blocksLeaving)
        fixture.session.refuseLeaving()
        try fixture.expectKept("back button or edge swipe")
        for start in [[VaultSession.Route.vault], [.vault, .entry(UUID())]] {
            fixture.session.leaveRefused = false
            fixture.session.path = start
            fixture.session.path = []
            try fixture.expectKept("popped to My Vaults from \(start.count) screen(s)")
        }
    }

    @Test("Unsaved changes: no other route replaces or locks the vault (another row, a picked file, Remove)")
    func otherRoutesRefused() async throws {
        let fixture = try await VaultBackFixture()
        let session = fixture.session
        try fixture.edit()
        await session.open(fixture.vaultB)
        try fixture.expectKept("another row")
        session.leaveRefused = false
        session.openNew()
        session.picked(try fixture.sandbox.file("C.kdbx"))
        try fixture.expectKept("Open Vault")
        session.leaveRefused = false
        session.locate(fixture.vaultA)
        session.picked(try fixture.sandbox.file("C.kdbx"))
        try fixture.expectKept("Locate…")
        session.leaveRefused = false
        session.remove(fixture.vaultA.id)
        try fixture.expectKept("Remove from List")
        #expect(session.vaults.library.records.contains { $0.id == fixture.vaultA.id })
    }

    @Test("An edit made while another row resolves is kept: the late open is refused")
    func editDuringResolution() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let database = try UnlockModelTests.database()
        let slowFile = try sandbox.file("Slow.kdbx")
        let (gate, open) = AsyncStream<Void>.makeStream()
        let (started, start) = AsyncStream<Void>.makeStream()
        let vaults = VaultsModel(store: sandbox.store, resolver: { _ in
            start.yield()
            for await _ in gate { break }
            return .url(slowFile)
        }, service: VaultsModelTests.patientService)
        let session = VaultSession(vaults: vaults, unlock: UnlockModel { _, _ in .success(.inMemory(database)) })
        session.picked(try sandbox.file("A.kdbx"))
        await VaultSessionTests.unlockAndWait(session)
        try vaults.recordOpened(slowFile)
        let slow = try #require(vaults.library.records.first { $0.name == "Slow.kdbx" })
        let late = Task { await session.open(slow) }
        for await _ in started { break }
        var group = try #require(session.unlock.group(EntryEditorTests.outline(session.unlock).id))
        group.name = "Edited"
        try session.unlock.update(group)
        open.yield()
        await late.value
        #expect(session.unlock.hasUnsavedChanges)
        #expect(session.unlock.fileURL?.lastPathComponent == "A.kdbx")
        #expect(session.leaveRefused)
    }

    @Test("Opening another vault locks the one left unlocked: a row, or a file from Open Vault")
    func anotherOpenLocks() async throws {
        let fixture = try await VaultBackFixture()
        let session = fixture.session
        session.path = []
        await session.open(fixture.vaultB)
        #expect(session.unlock.phase == .locked)
        #expect(session.unlock.database == nil)
        #expect(session.unlockedRow == nil)
        #expect(session.unlock.fileURL?.lastPathComponent == "B.kdbx")
        await VaultSessionTests.unlockAndWait(session)
        session.path = []
        #expect(session.unlockedRow == fixture.vaultB.id)
        session.openNew()
        session.picked(try fixture.sandbox.file("C.kdbx"))
        #expect(session.unlock.database == nil)
        #expect(session.unlockedRow == nil)
    }

    @Test("Removing the unlocked vault from the list locks it; removing another one does not")
    func removeLocks() async throws {
        let fixture = try await VaultBackFixture()
        fixture.session.path = []
        fixture.session.remove(fixture.vaultB.id)
        #expect(fixture.isOpened)
        fixture.session.remove(fixture.vaultA.id)
        #expect(fixture.session.unlock.phase == .locked)
        #expect(fixture.session.vaults.library.records.isEmpty)
    }

    @Test("Auto-lock and the device lock still lock a vault left unlocked on My Vaults")
    func autoLockOnMyVaults() async throws {
        let fixture = try await VaultBackFixture()
        let session = fixture.session
        session.path = []
        session.scenePhaseChanged(.background, at: AutoLockTests.at(0))
        session.scenePhaseChanged(.active, at: AutoLockTests.at(59))
        #expect(session.unlockedRow == fixture.vaultA.id, "back within the delay")
        session.scenePhaseChanged(.background, at: AutoLockTests.at(100))
        session.scenePhaseChanged(.active, at: AutoLockTests.at(160))
        #expect(session.unlock.phase == .locked)
        #expect(session.unlockedRow == nil)
        #expect(session.path.isEmpty)
        await session.open(fixture.vaultA)
        await VaultSessionTests.unlockAndWait(session)
        session.path = []
        #expect(session.unlockedRow == fixture.vaultA.id)
        session.deviceLocked()
        #expect(session.unlock.phase == .locked)
        #expect(session.unlockedRow == nil)
    }

    @Test("A lock takes down the question and the alert of the vault it closes")
    func lockClearsAlerts() async throws {
        let fixture = try await VaultBackFixture()
        try fixture.edit()
        fixture.session.requestLock()
        fixture.session.refuseLeaving()
        fixture.session.deviceLocked()
        #expect(!fixture.session.confirmingLock)
        #expect(!fixture.session.leaveRefused)
    }

    @Test("The unlocked vault stays in the list when hidden, pinned or not, and pins reorder as shown")
    func unlockedRowAlwaysListed() async throws {
        let fixture = try await VaultBackFixture()
        let vaults = fixture.session.vaults
        let idA = fixture.vaultA.id, idB = fixture.vaultB.id
        vaults.setHidden(true, idA)
        #expect(vaults.library.others(keeping: nil).map(\.id) == [idB])
        #expect(Set(vaults.library.others(keeping: idA).map(\.id)) == [idA, idB])
        vaults.pin(idA)
        vaults.pin(idB)
        #expect(vaults.library.pinned(keeping: nil).map(\.id) == [idB])
        try #require(vaults.library.pinned(keeping: idA).map(\.id) == [idA, idB])
        vaults.movePinned(from: IndexSet(integer: 1), to: 0, keeping: idA)
        #expect(vaults.library.pinned(keeping: idA).map(\.id) == [idB, idA])
    }
}
