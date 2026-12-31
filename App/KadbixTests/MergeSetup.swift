// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit
import SwiftUI
import Testing
@testable import Kadbix

/// A vault open with an edit, and its file as another device changed it (LOT-042, #41). The write and the file read again are
/// played. Synthetic content.
@MainActor
struct MergeSetup {
    /// What each reading of the file finds, in order; the last one again after that.
    final class PlayedFile: @unchecked Sendable {
        private let lock = NSLock()
        private var _versions: [Result<OpenedVault, DatabaseOpenError>] = []
        private var _reads = 0
        var reads: Int { lock.withLock { _reads } }

        func holds(_ versions: Result<OpenedVault, DatabaseOpenError>...) {
            lock.withLock { (_versions, _reads) = (versions, 0) }
        }

        func read() -> Result<OpenedVault, DatabaseOpenError> {
            lock.withLock {
                defer { _reads += 1 }
                return _versions.isEmpty ? .failure(.unreadable) : _versions[min(_reads, _versions.count - 1)]
            }
        }
    }

    nonisolated static let conflict = VaultWriteError.conflict(found: SaveMessageTests.fingerprint)
    let sandbox: VaultsModelTests.Sandbox
    let held = SaveStateTests.HeldSave()
    let file = PlayedFile()
    let session: VaultSession
    let url: URL
    /// The vault as it was opened: the entries "One" and "Two" at the top, "Three" in the group Sub.
    let opened: Database
    var unlock: UnlockModel { session.unlock }
    var flow: MergeFlow? { session.merges.flow }
    var row: VaultRecord.ID? { session.openRow?.id }

    /// `edits`: "One" is renamed "Mine" in the open vault.
    init(edits: Bool = true, keepRunning: @escaping UnlockModel.KeepRunning = { _ in {} }) async throws {
        sandbox = try VaultsModelTests.Sandbox()
        url = try sandbox.file("Family.kdbx")
        var start = try UnlockModelTests.database()
        var sub = Group(name: "Sub")
        sub.entries = [ImportFixture.entry("Three")]
        start.root.groups = [sub]
        start.root.entries = [ImportFixture.entry("One"), ImportFixture.entry("Two")]
        start.meta.recycleBinUUID = nil
        opened = start
        let (held, file, database) = (held, file, start)
        session = VaultSession(
            vaults: VaultsModelTests.patient(sandbox.store, biometricStore: BiometricUnlockTests.FakeStore()),
            unlock: UnlockModel(
                open: { _, _ in .success(.inMemory(database)) }, save: { await held.run($0, $1) },
                backups: sandbox.folder.appending(path: "Backups"), keepRunning: keepRunning),
            journal: SaveJournal(folder: sandbox.folder.appending(path: "Saves")))
        session.announce = { _ in }
        session.unlock.merging.reread = { _, _ in file.read() }
        session.picked(url)
        await VaultSessionTests.unlockAndWait(session)
        if edits { try rename("One", "Mine") }
    }

    /// An edit of the open vault.
    func rename(_ title: String, _ new: String) throws {
        var database = try #require(unlock.database)
        try Self.rename(title, new, in: &database)
        unlock.commit(database)
    }

    nonisolated static func entry(_ title: String, in database: Database?) -> Entry? {
        var pending = [database?.root].compactMap(\.self)
        while let group = pending.popLast() {
            if let entry = group.entries.first(where: { $0.field("Title")?.value.text == title }) { return entry }
            pending += group.groups
        }
        return nil
    }

    nonisolated static func renameSub(_ new: String, in database: inout Database, after: TimeInterval = 0) throws {
        var sub = try #require(database.root.groups.first)
        sub.name = new
        try database.update(sub, now: KDBXTimestamp(Date.now.addingTimeInterval(after)))
    }

    /// `after`: seconds from now, for a version that is later than the others.
    nonisolated static func rename(_ title: String, _ new: String, in database: inout Database, after: TimeInterval = 0) throws {
        var found = try #require(Self.entry(title, in: database))
        let index = try #require(found.fields.firstIndex { $0.key == "Title" })
        found.fields[index].value = .plain(new)
        try database.update(found, now: KDBXTimestamp(Date.now.addingTimeInterval(after)))
    }

    /// The file as it holds `database`: `mark` tells its content from another one's.
    nonisolated static func version(_ database: Database, _ mark: String, password: String = "") throws -> OpenedVault {
        OpenedVault(database: database, saving: VaultSaveContext(
            key: try CompositeKey(password: password, keyFile: nil), openOptions: DatabaseOpener.options(),
            fingerprint: fingerprint(mark)))
    }

    nonisolated static func fingerprint(_ mark: String) -> VaultFingerprint {
        VaultFingerprint(contents: Data(mark.utf8), modificationDate: nil)
    }

    /// The version of the other device: `change` made to the vault as it was opened.
    func theirs(_ mark: String = "theirs", password: String = "", _ change: (inout Database) throws -> Void) throws -> OpenedVault {
        var database = opened
        try change(&database)
        return try Self.version(database, mark, password: password)
    }

    /// The file has "Two" renamed: no question.
    func plainVersion() throws -> OpenedVault { try theirs { try Self.rename("Two", "Theirs", in: &$0) } }

    /// The file has "One" renamed too, later: a question.
    func disputedVersion() throws -> OpenedVault { try theirs { try Self.rename("One", "Theirs", in: &$0, after: 60) } }

    /// "Save", which finds another version of the file; returns once the merge screen has read it.
    @discardableResult
    func meetConflict() async throws -> MergeFlow {
        held.end(.failure(Self.conflict))
        #expect(await session.save() == .failed(Self.conflict))
        let flow = try #require(flow)
        await flow.task?.value
        return flow
    }

    func leave() { session.scenePhaseChanged(.background, at: LeavingSaveTests.clock) }
    func comeBack() { session.scenePhaseChanged(.active, at: LeavingSaveTests.clock.advanced(by: .seconds(1))) }

    func titles() -> [String] { ImportFixture.allTitles(unlock.database) }

    static func listing(_ flow: MergeFlow?) throws -> MergeListing {
        guard case .choosing(let listing)? = flow?.step else {
            throw ImportFixture.Refused(description: String(describing: flow.map { "\($0.step)" }))
        }
        return listing
    }
}
