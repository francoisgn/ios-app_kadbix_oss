// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit
import Testing
@testable import Kadbix

/// #300: what the editor still had to say when the vault locked, and a group deleted under a new entry's picker.
extension PlacesModelTests {
    @Test("The vault locks before that is said: it never is, neither over the locked vault nor once it is open again (#300, point 1)",
          arguments: [false, true])
    func restoredThenLocked(opensAgain: Bool) async throws {
        let fixture = try await Self.fixture()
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
        fixture.session.deviceLocked()
        if opensAgain { await VaultSessionTests.unlockAndWait(fixture.session) }
        // As SwiftUI does when it takes the alert away with the editor.
        editor.notice = nil
        #expect(fixture.places.notice == nil)
    }

    @Test("A group sent to the bin while a new entry's picker is up: said, and the entry does not go there (#300, point 3)")
    func newEntryGroupDeletedUnderPicker() async throws {
        let fixture = try await Self.fixture(binIsOff: true)
        let editor = EntryEditorModel(draft: try #require(fixture.unlock.newEntryDraft(in: fixture.old)), unlock: fixture.unlock)
        editor.draft.title.text = "Typed"
        #expect(!editor.save() && !editor.leaveRecycleBin())
        let picker = try #require(editor.groupPicker)
        let row = try Self.row(fixture.groupB, picker)
        var database = try #require(fixture.unlock.database)
        try database.moveGroup(fixture.groupB, to: fixture.bin, now: KDBXTimestamp(.now))
        fixture.unlock.commit(database)
        #expect(!picker.choose(row))
        #expect(picker.refusal == .destinationInBin)
        guard case .new(let parent, _) = editor.draft.target else { Issue.record("not a new entry"); return }
        #expect(parent == fixture.old, "the draft keeps the group it had")
    }
}
