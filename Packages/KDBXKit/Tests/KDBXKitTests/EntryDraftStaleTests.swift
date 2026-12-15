// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit
import Testing

/// LOT-040 part 1: a draft applied after other edits of its entry (docs/lots/LOT-040-edit-screens.md).
@Suite("Entry draft: stale drafts")
struct EntryDraftStaleTests {
    typealias Base = EntryDraftTests
    static let earlier = Base.earlier
    static let now = Base.now
    static let later = Base.later

    static func fixture(meta: Meta = Meta()) -> Base.Fixture { Base.fixture(meta: meta) }
    static func text(_ entry: Entry?, _ key: String) -> String? { Base.text(entry, key) }

    @Test("A draft is stale after another edit of its fields even when the history keeps nothing")
    func staleWithoutHistory() throws {
        var meta = Meta()
        meta.historyMaxItems = 0
        var fixture = Self.fixture(meta: meta)
        var draft = try #require(EntryDraft(editing: fixture.entry, in: fixture.database))
        var other = try #require(EntryDraft(editing: fixture.entry, in: fixture.database))
        other.title.text = "Edited elsewhere"
        try other.apply(to: &fixture.database, now: Self.now)
        draft.password.text = "late"
        #expect(throws: EntryDraftError.entryChanged(fixture.entry)) {
            try draft.apply(to: &fixture.database, now: Self.later)
        }
    }

    @Test("A draft read before another edit of its entry is refused, and the other edit stays")
    func staleDraft() throws {
        var fixture = Self.fixture()
        var draft = try #require(EntryDraft(editing: fixture.entry, in: fixture.database))
        var other = try #require(EntryDraft(editing: fixture.entry, in: fixture.database))
        other.title.text = "Edited elsewhere"
        try other.apply(to: &fixture.database, now: Self.now)
        draft.password.text = "late"
        #expect(throws: EntryDraftError.entryChanged(fixture.entry)) {
            try draft.apply(to: &fixture.database, now: Self.later)
        }
        #expect(Self.text(fixture.database.entry(fixture.entry), "Title") == "Edited elsewhere")
        #expect(Self.text(fixture.database.entry(fixture.entry), "Password") == "old-pw")
    }

    @Test("Edits outside the draft since it was made (place, icon, history) are kept, not refused")
    func otherEditsKept() throws {
        var fixture = Self.fixture()
        var first = try #require(EntryDraft(editing: fixture.entry, in: fixture.database))
        first.notes.text = "v1"
        try first.apply(to: &fixture.database, now: Self.earlier)
        var draft = try #require(EntryDraft(editing: fixture.entry, in: fixture.database))
        try fixture.database.moveEntry(fixture.entry, to: fixture.root, now: Self.now)
        var icon = try #require(fixture.database.entry(fixture.entry))
        icon.iconID = 5
        try fixture.database.update(icon, now: Self.now)
        try fixture.database.removeHistory(of: fixture.entry, at: [0])
        draft.password.text = "after"
        try draft.apply(to: &fixture.database, now: Self.later)
        let entry = try #require(fixture.database.entry(fixture.entry))
        #expect(fixture.database.parent(ofEntry: fixture.entry) == fixture.root)
        #expect(entry.iconID == 5)
        #expect(Self.text(entry, "Password") == "after")
        #expect(entry.history.map { $0.iconID } == [nil, 5])
        #expect(entry.times?.lastModification == Self.later)
    }

    @Test("A deleted entry's draft reports the unknown entry")
    func deletedEntry() throws {
        var meta = Meta()
        meta.recycleBinEnabled = false
        var fixture = Self.fixture(meta: meta)
        var draft = try #require(EntryDraft(editing: fixture.entry, in: fixture.database))
        _ = try fixture.database.deleteEntry(fixture.entry, recycleBinName: "Bin", now: Self.now)
        draft.title.text = "gone"
        #expect(throws: EntryDraftError.edit(.unknownEntry(fixture.entry))) {
            try draft.apply(to: &fixture.database, now: Self.later)
        }
    }
}
