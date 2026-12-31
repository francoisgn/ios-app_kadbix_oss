// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit
import Testing
@testable import Kadbix

/// "Always Merge Automatically" (#41): per vault, off by default, and never a conflict settled in silence.
@MainActor
@Suite("Merge: automatic", .timeLimit(.minutes(2)))
struct AutomaticMergeTests {
    typealias Setup = MergeSetup

    /// The first write meets a conflict, the second one lands.
    static func conflictThenLands(_ setup: Setup) {
        setup.held.end(.failure(MergeSetup.conflict))
        setup.held.end(.success(SaveStateTests.landed))
    }

    @Test("Nothing to ask: merged and saved by the one Save, no screen, then a summary")
    func alone() async throws {
        let setup = try await Setup()
        setup.session.mergesAutomatically = true
        setup.file.holds(.success(try setup.plainVersion()))
        Self.conflictThenLands(setup)
        #expect(await setup.session.save() == .saved(setup.url))
        #expect(setup.flow == nil && !setup.unlock.hasUnsavedChanges && setup.unlock.unreadFailures.isEmpty)
        #expect(setup.titles() == ["Mine", "Theirs", "Three"])
        #expect(setup.held.requests.last?.context.fingerprint == MergeSetup.fingerprint("theirs"))
        #expect(ImportFixture.allTitles(setup.unlock.saving?.base) == ["One", "Theirs", "Three"])
        let report = try #require(setup.unlock.shownMergeReport)
        #expect(report.isAutomatic && report.updated == 1 && report.settled == 0)
    }

    @Test("Off by default: the same save asks")
    func offByDefault() async throws {
        let setup = try await Setup()
        #expect(!setup.session.mergesAutomatically)
        setup.file.holds(.success(try setup.plainVersion()))
        try await setup.meetConflict()
        #expect(setup.held.requests.count == 1)
    }

    @Test("A question is never settled alone: nothing more is written, and the screen shows it")
    func asks() async throws {
        let setup = try await Setup()
        setup.session.mergesAutomatically = true
        setup.file.holds(.success(try setup.disputedVersion()))
        let flow = try await setup.meetConflict()
        #expect(setup.held.requests.count == 1)
        #expect(try Setup.listing(flow).questions.count == 1)
        #expect(setup.titles() == ["Mine", "Three", "Two"])
    }

    @Test("The merged vault is refused: the open vault and its edits stay, and the reason is said")
    func refused() async throws {
        let setup = try await Setup()
        setup.session.mergesAutomatically = true
        setup.file.holds(.success(try setup.plainVersion()))
        setup.held.end(.failure(MergeSetup.conflict))
        setup.held.end(.failure(.serialization(.structureMismatch)))
        #expect(await setup.session.save() == .failed(.serialization(.structureMismatch)))
        #expect(setup.titles() == ["Mine", "Three", "Two"] && setup.unlock.hasUnsavedChanges)
        #expect(setup.unlock.saveFailure?.problem == .write(.serialization(.structureMismatch)))
        #expect(setup.unlock.shownMergeReport == nil)
    }

    @Test("The file changes each time: merged again from what was merged, then left to the user")
    func changesAgain() async throws {
        let setup = try await Setup()
        setup.session.mergesAutomatically = true
        let first = try setup.plainVersion()
        var second = first.database
        try MergeSetup.rename("Three", "Fourth", in: &second)
        setup.file.holds(.success(first), .success(try MergeSetup.version(second, "second")))
        setup.held.end(.failure(MergeSetup.conflict))
        Self.conflictThenLands(setup)
        #expect(await setup.session.save() == .saved(setup.url))
        #expect(setup.titles() == ["Fourth", "Mine", "Theirs"])
        #expect(setup.unlock.shownMergeReport?.updated == 2)
        try setup.rename("Mine", "Again")
        for _ in 0...AutomaticMerge.attempts { setup.held.end(.failure(MergeSetup.conflict)) }
        #expect(await setup.session.save() == .failed(MergeSetup.conflict))
        #expect(setup.flow != nil && setup.titles().contains("Again"))
    }

    @Test("The vault locks by itself: merged too, and the summary shows at the next unlock; with a question the loss is said")
    func onLock() async throws {
        for disputed in [false, true] {
            let setup = try await Setup()
            setup.session.mergesAutomatically = true
            setup.file.holds(.success(disputed ? try setup.disputedVersion() : try setup.plainVersion()))
            Self.conflictThenLands(setup)
            setup.session.deviceLocked()
            #expect(setup.unlock.database == nil)
            let outcome = await setup.session.lockSave?.value
            #expect(outcome == (disputed ? .failed(MergeSetup.conflict) : .saved(setup.url)))
            #expect((setup.unlock.saveFailure?.lockedMeanwhile == true) == disputed)
            await VaultSessionTests.unlockAndWait(setup.session)
            #expect((setup.unlock.shownMergeReport?.isAutomatic == true) == !disputed)
        }
    }

    @Test("Not under an open editor, whose draft is of the entry as it was")
    func notUnderAnEditor() async throws {
        let setup = try await Setup()
        setup.session.mergesAutomatically = true
        setup.file.holds(.success(try setup.plainVersion()))
        setup.session.newEntry(in: try #require(setup.unlock.database?.root.uuid))
        setup.held.end(.failure(MergeSetup.conflict))
        setup.leave()
        _ = await setup.session.leavingSave?.value
        #expect(setup.held.requests.count == 1 && setup.file.reads == 0)
        #expect(setup.titles() == ["Mine", "Three", "Two"])
    }

    @Test("The choice is kept with the row, one vault at a time; a list saved before it reads as off")
    func stored() throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let vaults = VaultsModelTests.patient(sandbox.store)
        let first = try vaults.recordOpened(sandbox.file("A.kdbx")), second = try vaults.recordOpened(sandbox.file("B.kdbx"))
        vaults.setMergesAutomatically(true, for: first)
        let saved = try #require(sandbox.store.saved)
        #expect(saved.records.first { $0.id == first }?.mergesAutomatically == true)
        #expect(saved.records.first { $0.id == second }?.mergesAutomatically == false)
        try vaults.recordOpened(sandbox.file("A.kdbx"), row: first)
        #expect(vaults.library.records.first { $0.id == first }?.mergesAutomatically == true, "an open changes nothing to it")
        let older = try #require(String(bytes: try VaultLibraryStore.encode(saved), encoding: .utf8))
            .replacingOccurrences(of: #""mergesAutomatically":true,"#, with: "")
        #expect(!older.contains(#""mergesAutomatically":true"#))
        #expect(try VaultLibraryStore.decode(Data(older.utf8)).records.map(\.mergesAutomatically) == [false, false])
    }

    @Test("Turned on while the saved list cannot be read: kept once it reads again")
    func turnedOnWhileUnreadable() throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let url = try sandbox.file("A.kdbx"), path = sandbox.store.file.path(percentEncoded: false)
        try VaultsModelTests.patient(sandbox.store).recordOpened(url)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: path)
        let blocked = VaultsModelTests.patient(sandbox.store)
        let row = try blocked.recordOpened(url)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: path)
        blocked.setMergesAutomatically(true, for: row)
        #expect(sandbox.store.saved?.records.map(\.mergesAutomatically) == [true])
    }
}
