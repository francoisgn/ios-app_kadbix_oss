// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit
import Testing
@testable import Kadbix

/// LOT-042 (#41): when the merge screen may come, and what a lock does to it.
@MainActor
@Suite("Merge: when it shows", .timeLimit(.minutes(2)))
struct MergeShowingTests {
    typealias Setup = MergeSetup

    @Test("While something is being edited the merge does not cover it: the alert says to finish, then to tap Save")
    func notOverAnEditor() async throws {
        let setup = try await Setup()
        setup.file.holds(.success(try setup.plainVersion()))
        setup.session.newEntry(in: try #require(setup.unlock.database?.root.uuid))
        try #require(setup.session.editor != nil)
        setup.held.end(.failure(MergeSetup.conflict))
        setup.leave()
        _ = await setup.session.leavingSave?.value
        setup.comeBack()
        #expect(setup.flow == nil && setup.unlock.saveFailure?.problem == .write(MergeSetup.conflict))
        let advice = SaveMessage.consequence(.write(MergeSetup.conflict), lockedMeanwhile: false)
        #expect(advice.key.contains("tap Save") && advice.key.contains("merge"))
    }

    @Test("A conflict met on leaving the app: the file is read once the app is back; leaving again tries no save that is known to fail")
    func inTheBackground() async throws {
        let setup = try await Setup()
        setup.file.holds(.success(try setup.plainVersion()))
        setup.held.end(.failure(MergeSetup.conflict))
        setup.leave()
        _ = await setup.session.leavingSave?.value
        let flow = try #require(setup.flow)
        #expect(flow.step == .waiting && setup.file.reads == 0)
        #expect(SaveJournal(folder: setup.sandbox.folder.appending(path: "Saves")).leftovers().map(\.ending) == [.conflict])
        setup.comeBack()
        await flow.task?.value
        _ = try Setup.listing(flow)
        setup.leave()
        #expect(setup.session.leavingSave == nil && setup.flow === flow)
        setup.comeBack()
    }

    @Test("The vault locks by itself with the merge on screen: the screen goes, and the loss is said")
    func locks() async throws {
        let setup = try await Setup()
        setup.file.holds(.success(try setup.plainVersion()))
        let flow = try await setup.meetConflict()
        setup.held.end(.failure(MergeSetup.conflict))
        setup.session.deviceLocked()
        #expect(setup.flow == nil && flow.isClosed && setup.unlock.database == nil)
        _ = await setup.session.lockSave?.value
        #expect(setup.unlock.saveFailure?.lockedMeanwhile == true && setup.flow == nil)
    }

    @Test("Locked while the merge is saved: it lands, the unlock screen says saved, and the summary waits for the next unlock")
    func locksDuringTheSave() async throws {
        let setup = try await Setup()
        setup.file.holds(.success(try setup.plainVersion()))
        let flow = try await setup.meetConflict()
        flow.merge()
        await setup.held.started(2)
        setup.session.deviceLocked()
        setup.held.end(.success(SaveStateTests.landed))
        await StorageTests.until("the save is said") { setup.unlock.lateSave == .saved }
        #expect(setup.unlock.database == nil)
        await VaultSessionTests.unlockAndWait(setup.session)
        #expect(setup.unlock.shownMergeReport?.updated == 1)
    }
}
