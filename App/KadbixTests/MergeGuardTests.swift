// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit
import Testing
@testable import Kadbix

/// The guards of a merge (LOT-042, review of #395): what each one keeps from happening.
@MainActor
@Suite("Merge: guards", .timeLimit(.minutes(2)))
struct MergeGuardTests {
    typealias Setup = MergeSetup

    @Test("The open vault changed since the comparison, before or during the merge: nothing is saved, Try Again compares anew",
          arguments: [false, true])
    func vaultChanged(isDuring: Bool) async throws {
        let setup = try await Setup()
        setup.file.holds(.success(try setup.plainVersion()))
        let flow = try await setup.meetConflict()
        if isDuring { flow.merge() }
        try setup.rename("Three", "Edited since")
        if !isDuring { flow.merge() }
        await flow.task?.value
        #expect(flow.step == .failed(.vaultChanged) && setup.held.requests.count == 1)
        flow.tryAgain()
        let again = try #require(setup.flow)
        #expect(again !== flow)
        await again.task?.value
        #expect(try Setup.listing(again).toFile.map(\.item.name).contains("Edited since"))
    }

    @Test("An earlier failure is still to be read: its alert comes, not the merge under it")
    func unreadFailure() async throws {
        let setup = try await Setup()
        setup.held.end(.failure(.access(.unavailable)))
        await setup.session.save()
        setup.held.end(.failure(MergeSetup.conflict))
        await setup.session.save()
        #expect(setup.flow == nil && setup.unlock.saveFailure?.problem == .write(MergeSetup.conflict))
    }

    @Test("A save that was stopped reads the file no more")
    func stoppedAutomaticMerge() async throws {
        let setup = try await Setup()
        setup.file.holds(.success(try setup.plainVersion()))
        let control = SaveControl(), file = setup.file, landed = SaveStateTests.landed
        control.stop()
        let request = VaultSaveRequest(
            database: try #require(setup.unlock.database), context: try #require(setup.unlock.saving), url: setup.url, presenter: nil,
            vault: UUID(), backups: setup.sandbox.folder)
        let merge = AutomaticMerge(
            base: setup.opened, reread: { _, _ in file.read() }, write: { _, _ in .success(landed) })
        #expect(await merge.run(after: MergeSetup.conflict, of: request, control).result == .failure(MergeSetup.conflict))
        #expect(file.reads == 0)
    }

    // A group has no history to tell which version is the older one: only the base does.

    @Test("A group settled, then the file changes again: not asked twice, since the version merged is the base")
    func groupBase() async throws {
        let setup = try await Setup()
        var mine = try #require(setup.unlock.database)
        try MergeSetup.renameSub("Mine", in: &mine, after: 10)
        setup.unlock.commit(mine)
        let first = try setup.theirs { try MergeSetup.renameSub("Theirs", in: &$0, after: 5) }
        var second = first.database
        try MergeSetup.rename("Two", "Later", in: &second)
        setup.file.holds(.success(first), .success(try MergeSetup.version(second, "second")))
        let flow = try await setup.meetConflict()
        flow.choose(.mine, for: try #require(try Setup.listing(flow).questions.first))
        flow.merge()
        await setup.held.started(2)
        setup.held.end(.failure(MergeSetup.conflict))
        await StorageTests.until("the second comparison") { flow.hasChangedAgain && flow.step != .reading }
        #expect(try Setup.listing(flow).questions.isEmpty)
        #expect(flow.choices.isEmpty && !flow.canSwipeAway, "what was decided would go with a swipe")
    }

    @Test("Renamed there twice, between two automatic merges: the second name is taken without a question")
    func automaticGroupBase() async throws {
        let setup = try await Setup()
        setup.session.mergesAutomatically = true
        let first = try setup.theirs { try MergeSetup.renameSub("First", in: &$0, after: 5) }
        var second = first.database
        try MergeSetup.renameSub("Second", in: &second, after: 10)
        setup.file.holds(.success(first), .success(try MergeSetup.version(second, "second")))
        setup.held.end(.failure(MergeSetup.conflict))
        AutomaticMergeTests.conflictThenLands(setup)
        #expect(await setup.session.save() == .saved(setup.url))
        #expect(setup.unlock.database?.root.groups.first?.name == "Second")
    }

    // MARK: What is said and shown

    @Test("Once a save met the conflict, Not Saved says that a lock drops the changes; no more once saved")
    func warnsBeforeALock() async throws {
        let setup = try await Setup()
        #expect(!setup.unlock.merging.hasConflict)
        setup.file.holds(.success(try setup.plainVersion()))
        try await setup.meetConflict().dismiss()
        #expect(setup.unlock.merging.hasConflict)
        let said = UnsavedChanges(hasConflict: true).explanation
        #expect(said.key.contains("only until this vault locks") && said.key.contains("Tap Save"))
        #expect(try SaveMessageTests.french(said) != "MISSING")
        let flow = try await setup.meetConflict()
        flow.merge()
        await setup.held.started(3)
        setup.held.end(.success(SaveStateTests.landed))
        await flow.task?.value
        #expect(!setup.unlock.merging.hasConflict)
    }

    @Test("Two automatic merges with the same numbers: VoiceOver hears each of them")
    func announcedTwice() async throws {
        let setup = try await Setup()
        setup.session.mergesAutomatically = true
        let log = EventLog()
        setup.session.announce = { log.add($0) }
        var there = setup.opened
        for (turn, names) in [("Two", "First"), ("First", "Second")].enumerated() {
            if turn > 0 { try setup.rename("Mine", "Mine again") }
            try MergeSetup.rename(names.0, names.1, in: &there, after: Double(turn + 1) * 5)
            setup.file.holds(.success(try MergeSetup.version(there, names.1)))
            AutomaticMergeTests.conflictThenLands(setup)
            setup.session.startSave()
            await StorageTests.until("save \(turn)") { !setup.unlock.hasUnsavedChanges }
            #expect(setup.unlock.shownMergeReport?.updated == 1)
        }
        let merged = String(localized: "Changes merged and saved")
        for _ in 0..<500 where log.events.count < 2 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(log.events == [merged, merged])
    }

    @Test("Two long values that start alike are shown from their first difference")
    func excerpts() {
        let start = (1...9).map { "line \($0)" }.joined(separator: "\n") + "\nthe end is "
        #expect(MergeListing.excerpt(of: start + "mine", against: start + "theirs") == "…the end is mine")
        #expect(MergeListing.excerpt(of: start + "theirs\nmore", against: start + "mine") == "…the end is theirs\nmore")
        let long = String(repeating: "a", count: 200)
        #expect(MergeListing.excerpt(of: long + "b", against: long) == "…" + String(repeating: "a", count: 40) + "b")
        #expect(MergeListing.excerpt(of: "short", against: "shore") == "short")
        #expect(MergeListing.excerpt(of: "", against: start).isEmpty)
    }
}
