// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit
import SwiftUI
import Testing
@testable import Kadbix

/// LOT-042 (#41): a save meets another version of the file, the user compares and merges. The merged vault is the open one only once
/// its save has landed.
@MainActor
@Suite("Merge: the screen's model", .timeLimit(.minutes(2)))
struct MergeFlowTests {
    typealias Setup = MergeSetup

    @Test("A conflict opens the merge, not an alert: what comes from the file, what goes to it, nothing changed yet")
    func opens() async throws {
        let setup = try await Setup()
        setup.file.holds(.success(try setup.plainVersion()))
        let flow = try await setup.meetConflict()
        let listing = try Setup.listing(flow)
        #expect(listing.questions.isEmpty)
        #expect(listing.fromFile.map(\.item.name) == ["Theirs"] && listing.toFile.map(\.item.name) == ["Mine"])
        #expect(listing.fromFile.first?.differences == [.field("Title")] && listing.fromFile.first?.kinds == [.edited])
        #expect(setup.unlock.unreadFailures.isEmpty, "the merge screen says it")
        #expect(setup.titles() == ["Mine", "Three", "Two"] && setup.unlock.hasUnsavedChanges)
        #expect(setup.unlock.saveCanWork && setup.held.requests.count == 1)
    }

    @Test("Merge and Save: saved over the version that was read; only then the open vault is the merged one, and that version the base")
    func merges() async throws {
        let setup = try await Setup()
        let theirs = try setup.plainVersion()
        setup.file.holds(.success(theirs))
        let flow = try await setup.meetConflict()
        flow.merge()
        await setup.held.started(2)
        #expect(flow.step == .saving && !flow.canClose && setup.unlock.isSaving)
        #expect(setup.titles() == ["Mine", "Three", "Two"], "not before the save has landed")
        let request = try #require(setup.held.requests.last)
        #expect(ImportFixture.allTitles(request.database) == ["Mine", "Theirs", "Three"])
        #expect(request.context.fingerprint == Setup.fingerprint("theirs"))
        setup.held.end(.success(SaveStateTests.landed))
        await flow.task?.value
        #expect(setup.flow == nil && !setup.unlock.hasUnsavedChanges && !setup.unlock.isSaving)
        #expect(setup.titles() == ["Mine", "Theirs", "Three"])
        #expect(setup.unlock.saving?.fingerprint == SaveStateTests.landed)
        #expect(ImportFixture.allTitles(setup.unlock.saving?.base) == ["One", "Theirs", "Three"])
        let report = try #require(setup.unlock.shownMergeReport)
        #expect(report.updated == 1 && report.settled == 0 && !report.isAutomatic && !report.isEmpty)
        setup.unlock.merging.reportRead()
        #expect(setup.unlock.shownMergeReport == nil)
        // The next save is an ordinary one, and its content the next base.
        try setup.rename("Mine", "Later")
        setup.held.end(.success(SaveStateTests.landed))
        #expect(await setup.session.save() == .saved(setup.url))
        #expect(ImportFixture.allTitles(setup.unlock.saving?.base) == ["Later", "Theirs", "Three"])
    }

    @Test("The merge's save fails: the open vault and its edits stay, the screen says why, Try Again keeps the choices",
          arguments: SaveMessageTests.errors.filter { $0 != MergeSetup.conflict })
    func saveFails(error: VaultWriteError) async throws {
        let setup = try await Setup()
        setup.file.holds(.success(try setup.disputedVersion()))
        let flow = try await setup.meetConflict()
        let question = try #require(try Setup.listing(flow).questions.first)
        flow.choose(.mine, for: question)
        flow.merge()
        await setup.held.started(2)
        setup.held.end(.failure(error))
        await flow.task?.value
        #expect(flow.step == .failed(.save(.write(error))))
        #expect(setup.titles() == ["Mine", "Three", "Two"] && setup.unlock.hasUnsavedChanges)
        #expect(ImportFixture.allTitles(setup.unlock.saving?.base) == ["One", "Three", "Two"])
        #expect(setup.unlock.unreadFailures.isEmpty && setup.unlock.shownMergeReport == nil)
        flow.tryAgain()
        #expect(flow.side(of: question) == .mine)
        flow.merge()
        await setup.held.started(3)
        setup.held.end(.success(SaveStateTests.landed))
        await flow.task?.value
        #expect(setup.titles() == ["Mine", "Three", "Two"] && !setup.unlock.hasUnsavedChanges)
        #expect(setup.unlock.shownMergeReport?.settled == 1)
    }

    @Test("Stopped, or out of background time: nothing merged, the edits stay")
    func stopped() async throws {
        var expire: (@MainActor @Sendable () -> Void)?
        let setup = try await Setup(keepRunning: { expire = $0; return {} })
        setup.file.holds(.success(try setup.plainVersion()))
        let flow = try await setup.meetConflict()
        flow.merge()
        await setup.held.started(2)
        #expect(flow.canStop)
        flow.stop()
        await flow.task?.value
        _ = try Setup.listing(flow)
        flow.merge()
        await setup.held.started(3)
        expire?()
        await flow.task?.value
        #expect(flow.step == .failed(.save(.timeUp)))
        #expect(setup.titles() == ["Mine", "Three", "Two"] && setup.unlock.hasUnsavedChanges && !setup.unlock.isSaving)
    }

    @Test("A question: the later version is suggested; the user's choice is kept, the other version goes to the history")
    func question() async throws {
        let setup = try await Setup()
        setup.file.holds(.success(try setup.disputedVersion()))
        let flow = try await setup.meetConflict()
        let question = try #require(try Setup.listing(flow).questions.first)
        #expect(question.kind == .edited && question.suggested == .theirs && flow.side(of: question) == .theirs)
        #expect(question.mine.values.map(\.text) == ["Mine"] && question.theirs.values.map(\.text) == ["Theirs"])
        flow.choose(.mine, for: question)
        flow.merge()
        await setup.held.started(2)
        setup.held.end(.success(SaveStateTests.landed))
        await flow.task?.value
        let kept = try #require(MergeSetup.entry("Mine", in: setup.unlock.database))
        #expect(kept.history.contains { $0.field("Title")?.value.text == "Theirs" })
    }

    @Test("The file changes again before the merge is saved: compared again, what was decided is not asked twice, and Cancel undoes it all")
    func changesAgain() async throws {
        let setup = try await Setup()
        let first = try setup.disputedVersion()
        var second = first.database
        try MergeSetup.rename("Three", "Fourth", in: &second)
        setup.file.holds(.success(first), .success(try MergeSetup.version(second, "second")))
        let flow = try await setup.meetConflict()
        flow.choose(.mine, for: try #require(try Setup.listing(flow).questions.first))
        flow.merge()
        await setup.held.started(2)
        setup.held.end(.failure(MergeSetup.conflict))
        await flow.task?.value
        await StorageTests.until("the second comparison") { flow.hasChangedAgain && flow.step != .reading }
        let listing = try Setup.listing(flow)
        #expect(listing.questions.isEmpty && listing.fromFile.map(\.item.name) == ["Fourth"])
        #expect(setup.titles() == ["Mine", "Three", "Two"], "the open vault is still the user's own")
        flow.merge()
        await setup.held.started(3)
        #expect(setup.held.requests.last?.context.fingerprint == MergeSetup.fingerprint("second"))
        setup.held.end(.success(SaveStateTests.landed))
        await flow.task?.value
        #expect(setup.titles() == ["Fourth", "Mine", "Two"])
        #expect(ImportFixture.allTitles(setup.unlock.saving?.base) == ["Fourth", "Theirs", "Two"])
        let report = try #require(setup.unlock.shownMergeReport)
        #expect(report.updated == 1 && report.settled == 1, "both merges are told")
    }

    @Test("Cancel: the edits stay, no alert comes for what was just read, and Save opens the merge again")
    func cancel() async throws {
        let setup = try await Setup()
        setup.file.holds(.success(try setup.plainVersion()))
        let flow = try await setup.meetConflict()
        flow.dismiss()
        #expect(setup.flow == nil && flow.isClosed && flow.step == .waiting, "nothing of the file is kept")
        #expect(setup.unlock.hasUnsavedChanges && setup.unlock.unreadFailures.isEmpty)
        setup.session.refuseLeaving()
        #expect(setup.session.leaveRefusal == .unsaved, "Save can still help")
        let again = try await setup.meetConflict()
        #expect(again !== flow)
    }

    @Test("The file cannot be compared: why, and Try Again reads it again", arguments: [DatabaseOpenError.unreadable, .damaged, .tooLarge])
    func cannotRead(error: DatabaseOpenError) async throws {
        let setup = try await Setup()
        setup.file.holds(.failure(error), .success(try setup.plainVersion()))
        let flow = try await setup.meetConflict()
        #expect(flow.step == .failed(.open(error)) && flow.canClose)
        flow.tryAgain()
        await flow.task?.value
        _ = try Setup.listing(flow)
    }

    @Test("Another vault in place of the file is never merged")
    func otherVault() async throws {
        let setup = try await Setup()
        setup.file.holds(.success(try setup.theirs { $0.root.uuid = UUID() }))
        #expect(try await setup.meetConflict().step == .failed(.otherVault))
    }

    // MARK: The key

    @Test("The file has another key: asked for, tried again when wrong, then the merge is saved with it and the device forgets the old one")
    func newKey() async throws {
        let setup = try await Setup()
        let row = try #require(setup.row)
        _ = setup.session.vaults.enableBiometrics("old", for: row)
        let theirs = try setup.theirs(password: "new") { database in
            try MergeSetup.rename("Two", "Theirs", in: &database)
            database.meta.masterKeyChanged = KDBXTimestamp(.now)
        }
        setup.file.holds(.failure(.wrongPassword))
        setup.session.merges.openFile = { _, typed in typed.password == "new" ? .success(theirs) : .failure(.wrongPassword) }
        let flow = try await setup.meetConflict()
        #expect(flow.step == .locked(nil))
        flow.password = "typo"
        flow.unlockFile()
        #expect(flow.password.isEmpty)
        await flow.task?.value
        #expect(flow.step == .locked(.wrongPassword))
        flow.password = "new"
        flow.unlockFile()
        await flow.task?.value
        flow.merge()
        await setup.held.started(2)
        #expect(setup.held.requests.last?.context.key.rawKey == theirs.saving.key.rawKey)
        #expect(setup.session.openRow?.biometrics == .enabled, "not before the save has landed")
        setup.held.end(.success(SaveStateTests.landed))
        await flow.task?.value
        #expect(setup.unlock.saving?.key.rawKey == theirs.saving.key.rawKey)
        #expect(setup.session.openRow?.biometrics == nil, "the stored password opens the file no more")
    }

    @Test("An older copy came back with its old key: the open vault's key, changed later, stays")
    func olderKey() async throws {
        let setup = try await Setup(edits: false)
        var mine = try #require(setup.unlock.database)
        mine.meta.masterKeyChanged = KDBXTimestamp(.now)
        try MergeSetup.rename("One", "Mine", in: &mine)
        setup.unlock.commit(mine)
        let key = try #require(setup.unlock.saving?.key.rawKey)
        let theirs = try setup.theirs(password: "older") { $0.meta.masterKeyChanged = KDBXTimestamp(secondsSinceYearOne: 1) }
        setup.file.holds(.failure(.wrongPassword))
        setup.session.merges.openFile = { _, _ in .success(theirs) }
        let flow = try await setup.meetConflict()
        flow.unlockFile()
        await flow.task?.value
        flow.merge()
        await setup.held.started(2)
        #expect(setup.held.requests.last?.context.key.rawKey == key)
        #expect(setup.held.requests.last?.context.fingerprint == MergeSetup.fingerprint("theirs"))
        setup.held.end(.success(SaveStateTests.landed))
        await flow.task?.value
    }
}
