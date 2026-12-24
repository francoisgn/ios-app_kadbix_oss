// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit
import Testing
@testable import Kadbix

/// #299 and #300 with `ui.vault_back` (#275): the vault stays unlocked behind My Vaults, where nothing of it is said or deleted.
extension DeleteModelTests {
    enum Then: CaseIterable { case stays, comesBack, opensAnother }

    /// Back to My Vaults with everything saved, then what the user does next.
    static func leave(_ fixture: Places.Fixture, then: Then) async throws {
        fixture.unlock.hasUnsavedChanges = false
        fixture.session.path = []
        #expect(fixture.session.isOpened && fixture.session.path.isEmpty, "left unlocked")
        switch then {
        case .stays: break
        case .comesBack: fixture.session.path = [.vault]
        case .opensAnother:
            fixture.session.picked(try fixture.sandbox.file("B.kdbx"))
            await VaultSessionTests.unlockAndWait(fixture.session)
        }
    }

    @Test("Back on My Vaults, the question and the message are gone, and a late answer deletes nothing, whatever comes next",
          arguments: Then.allCases)
    func leftUnlocked(then: Then) async throws {
        let fixture = try await Places.fixture()
        fixture.places.startDelete(.object(.entry(fixture.known)))
        let question = try #require(fixture.places.question)
        fixture.places.say(.restored(name: "Known", group: "B", fallback: nil))
        try await Self.leave(fixture, then: then)
        #expect(fixture.places.question == nil && fixture.places.notice == nil)
        fixture.places.deleteForGood(question)
        await fixture.places.next?.value
        #expect(fixture.unlock.database?.entry(fixture.known) != nil)
        #expect(!fixture.unlock.hasUnsavedChanges)
        #expect(fixture.places.question == nil && fixture.places.notice == nil)
    }

    @Test("A refusal that waits for the question to go is dropped by going back to My Vaults", arguments: Then.allCases)
    func leftWhileWaiting(then: Then) async throws {
        let fixture = try await Places.fixture()
        fixture.places.startDelete(.object(.entry(fixture.known)))
        let question = try #require(fixture.places.question)
        fixture.unlock.isSaving = true
        fixture.places.deleteForGood(question)
        let next = fixture.places.next
        fixture.unlock.isSaving = false
        try await Self.leave(fixture, then: then)
        await next?.value
        #expect(fixture.places.notice == nil && fixture.places.question == nil)
    }

    @Test("Behind My Vaults nothing moves, is restored, deleted or asked; a picker kept from before moves nothing (review of #316)")
    func actsBehindMyVaults() async throws {
        let fixture = try await Places.fixture()
        fixture.places.startMove(.entry(fixture.top))
        let picker = try #require(fixture.places.picker), row = try Places.row(fixture.groupB, picker)
        try await Self.leave(fixture, then: .stays)
        for object in [DatabaseObject.entry(fixture.inA), .entry(fixture.known)] { fixture.places.startDelete(.object(object)) }
        fixture.places.restore(.entry(fixture.lost))
        fixture.places.startMove(.entry(fixture.top))
        #expect(fixture.places.picker == nil && fixture.places.question == nil)
        fixture.session.path = [.vault]
        #expect(!picker.choose(row) && !fixture.unlock.hasUnsavedChanges)
    }

    @Test("What an editor still had to say is not said once its vault was left (#300, point 1)", arguments: Then.allCases)
    func restoredThenLeft(then: Then) async throws {
        let fixture = try await Places.fixture()
        let editor = try #require(fixture.session.entryEditor(fixture.inA))
        editor.draft.title.text = "Edited"
        var database = try #require(fixture.unlock.database)
        var other = try #require(database.entry(fixture.inA))
        other.fields[0].value = .plain("Elsewhere")
        try database.update(other, now: KDBXTimestamp(.now))
        try database.deleteEntry(fixture.inA, recycleBinName: "Bin", now: KDBXTimestamp(.now))
        fixture.unlock.commit(database)
        #expect(!editor.save() && !editor.leaveRecycleBin())
        #expect(editor.notice == .changedElsewhere)
        try await Self.leave(fixture, then: then)
        editor.notice = nil
        #expect(fixture.places.notice == nil)
    }

    @Test("A delete is an unsaved change: from the entry's screen the list comes back, and My Vaults is refused until it is saved")
    func deleteBlocksLeaving() async throws {
        let fixture = try await Places.fixture()
        fixture.session.path = [.vault, .entry(fixture.inA)]
        fixture.places.startDelete(.object(.entry(fixture.inA)))
        #expect(fixture.session.path == [.vault] && !fixture.session.leaveRefused, "the list, without a refusal")
        #expect(fixture.places.notice == .recycled(name: "In A", entries: 0, groups: 0))
        fixture.places.noticeRead()
        fixture.session.path = []
        #expect(fixture.session.path == [.vault] && fixture.session.leaveRefused)
        #expect(fixture.unlock.hasUnsavedChanges)
        fixture.unlock.hasUnsavedChanges = false
        fixture.session.leaveRefused = false
        fixture.session.path = []
        #expect(fixture.session.path.isEmpty && fixture.session.isOpened)
    }
}
