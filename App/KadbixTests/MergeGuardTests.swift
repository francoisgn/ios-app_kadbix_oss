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

    @Test("Saved with a new key file, also when the file changed again in between: it is remembered, the old one is not",
          arguments: [false, true])
    func newKeyFile(changesAgain: Bool) async throws {
        let setup = try await Setup()
        let row = try #require(setup.row)
        let (old, new) = (try setup.sandbox.file("old.key"), try setup.sandbox.file("new.key"))
        setup.session.vaults.rememberKeyFile(old, for: row)
        let theirs = try setup.theirs(password: "new") { try MergeSetup.rename("Two", "Theirs", in: &$0) }
        setup.file.holds(.failure(.wrongPassword), .success(theirs))
        setup.session.merges.openFile = { _, typed in typed.keyFile == new ? .success(theirs) : .failure(.wrongPassword) }
        let flow = try await setup.meetConflict()
        flow.setKeyFile(new)
        flow.unlockFile()
        await flow.task?.value
        flow.merge()
        await setup.held.started(2)
        if changesAgain {
            setup.held.end(.failure(MergeSetup.conflict))
            await StorageTests.until("the second comparison") { flow.hasChangedAgain && flow.step != .reading }
            #expect(!flow.canSwipeAway, "what was decided would go")
            flow.merge()
            await setup.held.started(3)
        }
        setup.held.end(.success(SaveStateTests.landed))
        await flow.task?.value
        #expect(setup.unlock.keyFileURL == new)
        let record = try #require(setup.session.openRow)
        #expect(await setup.session.vaults.keyFile(for: record) == .found(new))
    }

    @Test("Locked while the merge is saved with the new key: the device forgets the old one all the same")
    func newKeyAfterALock() async throws {
        let setup = try await Setup()
        let row = try #require(setup.row)
        let old = try setup.sandbox.file("old.key")
        setup.session.vaults.rememberKeyFile(old, for: row)
        setup.unlock.setKeyFile(old)
        _ = setup.session.vaults.enableBiometrics("old", for: row)
        let theirs = try setup.theirs(password: "new") { try MergeSetup.rename("Two", "Theirs", in: &$0) }
        setup.file.holds(.failure(.wrongPassword))
        setup.session.merges.openFile = { _, _ in .success(theirs) }
        let flow = try await setup.meetConflict()
        flow.password = "new"
        flow.unlockFile()
        await flow.task?.value
        #expect(!flow.canSwipeAway, "the key would have to be typed again")
        flow.merge()
        await setup.held.started(2)
        setup.session.deviceLocked()
        setup.unlock.biometryKind = .faceID
        setup.held.end(.success(SaveStateTests.landed))
        await StorageTests.until("the old password is forgotten") { setup.session.openRow?.biometrics == nil }
        #expect(setup.unlock.keyFileURL == nil && setup.session.openRow?.keyFileBookmark == nil && setup.unlock.biometryKind == nil)
    }

    @Test("Another vault is on screen when that save lands: its key file stays, and only the saved vault's is forgotten")
    func newKeyOfAnotherVault() async throws {
        let setup = try await Setup()
        let row = try #require(setup.row)
        setup.session.vaults.rememberKeyFile(try setup.sandbox.file("old.key"), for: row)
        _ = setup.session.vaults.enableBiometrics("old", for: row)
        let theirs = try setup.theirs(password: "new") { try MergeSetup.rename("Two", "Theirs", in: &$0) }
        setup.file.holds(.failure(.wrongPassword))
        setup.session.merges.openFile = { _, _ in .success(theirs) }
        let flow = try await setup.meetConflict()
        flow.unlockFile()
        await flow.task?.value
        flow.merge()
        await setup.held.started(2)
        setup.session.deviceLocked()
        let own = try setup.sandbox.file("other.key")
        setup.session.path = []
        setup.session.picked(try setup.sandbox.file("Other.kdbx"))
        setup.unlock.setKeyFile(own)
        setup.held.end(.success(SaveStateTests.landed))
        let saved = { setup.session.vaults.library.records.first { $0.id == row } }
        await StorageTests.until("the old password is forgotten") { saved()?.biometrics == nil }
        #expect(saved() != nil && saved()?.keyFileBookmark == nil)
        #expect(setup.unlock.keyFileURL == own)
    }

    @Test("What is typed goes when the app leaves, and with the merge; a swipe does not take it")
    func typedKey() async throws {
        let setup = try await Setup()
        setup.file.holds(.failure(.wrongPassword))
        let flow = try await setup.meetConflict()
        #expect(flow.canSwipeAway)
        flow.password = "typed"
        #expect(!flow.canSwipeAway)
        setup.leave()
        #expect(flow.password.isEmpty)
        setup.comeBack()
        flow.password = "typed"
        flow.setKeyFile(setup.url)
        flow.dismiss()
        #expect(flow.password.isEmpty && flow.keyFile == nil)
    }

    @Test("The password was changed elsewhere by a clock that is behind: the file keeps its new key")
    func newKeyWithAnOlderDate() async throws {
        let setup = try await Setup(edits: false)
        // As it was opened, and as it is: nothing of the key was changed here.
        var opened = try #require(setup.unlock.database)
        opened.meta.masterKeyChanged = KDBXTimestamp(.now)
        setup.unlock.commit(opened)
        setup.unlock.saving?.base = opened
        try setup.rename("One", "Mine")
        let theirs = try setup.theirs(password: "new") { $0.meta.masterKeyChanged = KDBXTimestamp(secondsSinceYearOne: 1) }
        setup.file.holds(.failure(.wrongPassword))
        setup.session.merges.openFile = { _, _ in .success(theirs) }
        let flow = try await setup.meetConflict()
        flow.unlockFile()
        await flow.task?.value
        flow.merge()
        await setup.held.started(2)
        #expect(setup.held.requests.last?.context.key.rawKey == theirs.saving.key.rawKey)
        setup.held.end(.success(SaveStateTests.landed))
        await flow.task?.value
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
