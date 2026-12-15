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
    static let expiry = Base.expiry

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
        icon.times?.usageCount = 8
        icon.times?.lastAccess = Self.now
        try fixture.database.update(icon, now: Self.now)
        try fixture.database.removeHistory(of: fixture.entry, at: [0])
        draft.password.text = "after"
        try draft.apply(to: &fixture.database, now: Self.later)
        let entry = try #require(fixture.database.entry(fixture.entry))
        #expect(fixture.database.parent(ofEntry: fixture.entry) == fixture.root)
        #expect(entry.iconID == 5)
        #expect(entry.times?.usageCount == 8)
        #expect(entry.times?.lastAccess == Self.now)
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

    /// What another edit changed between the draft and its apply.
    enum OtherEdit: String, CaseIterable {
        case protection, addedField, valueBytes, tags, expires, expiryDate
    }

    @Test("Another edit of protection, fields, value bytes, tags or expiry makes the draft stale", arguments: OtherEdit.allCases)
    func staleOn(_ other: OtherEdit) throws {
        var fixture = Self.fixture()
        var draft = try #require(EntryDraft(editing: fixture.entry, in: fixture.database))
        var entry = try #require(fixture.database.entry(fixture.entry))
        switch other {
        case .protection: entry.fields[1].value = .secret("alice")
        case .addedField: entry.fields.append(EntryField(key: "Extra", value: .plain("x")))
        case .valueBytes: entry.fields[1].value = .plain("alice\u{301}")
        case .tags: entry.tags = "web;sample"
        case .expires: entry.times?.expires = false
        case .expiryDate: entry.times?.expiry = Self.expiry
        }
        try fixture.database.update(entry, now: Self.now)
        draft.notes.text = "late"
        #expect(throws: EntryDraftError.entryChanged(fixture.entry)) {
            try draft.apply(to: &fixture.database, now: Self.later)
        }
    }

    /// What another edit retyped in the other Unicode normal form.
    enum NormalForm: String, CaseIterable {
        case value, key, tag
    }

    @Test("Another edit that only changes the normal form of a value, a key or a tag makes the draft stale",
          arguments: NormalForm.allCases)
    func staleOnNormalForm(_ part: NormalForm) throws {
        let nfc = "caf\u{E9}", nfd = "cafe\u{301}"
        var fixture = Self.fixture()
        var entry = try #require(fixture.database.entry(fixture.entry))
        entry.fields[1].value = .plain(nfd)
        entry.fields[6].key = nfd
        entry.tags = nfd
        try fixture.database.update(entry, now: Self.earlier)
        var draft = try #require(EntryDraft(editing: fixture.entry, in: fixture.database))
        var other = try #require(fixture.database.entry(fixture.entry))
        switch part {
        case .value: other.fields[1].value = .plain(nfc)
        case .key: other.fields[6].key = nfc
        case .tag: other.tags = nfc
        }
        try fixture.database.update(other, now: Self.now)
        draft.notes.text = "late"
        #expect(throws: EntryDraftError.entryChanged(fixture.entry)) {
            try draft.apply(to: &fixture.database, now: Self.later)
        }
    }

    // MARK: Recycle bin (on by default, KDBX-NOTES G23)

    @Test("An entry deleted into the bin after its draft was made is not edited there")
    func recycledSinceDraft() throws {
        var fixture = Self.fixture()
        var draft = try #require(EntryDraft(editing: fixture.entry, in: fixture.database))
        #expect(try fixture.database.deleteEntry(fixture.entry, recycleBinName: "Bin", now: Self.now) == .recycled)
        let before = ModelDump.text(fixture.database)
        draft.title.text = "edited after delete"
        #expect(throws: EntryDraftError.inRecycleBin(fixture.entry)) {
            try draft.apply(to: &fixture.database, now: Self.later)
        }
        #expect(ModelDump.text(fixture.database) == before)

        // A draft made while the entry is in the bin edits it there: the user chose that entry.
        var inBin = try #require(EntryDraft(editing: fixture.entry, in: fixture.database))
        inBin.title.text = "edited in the bin"
        #expect(try inBin.apply(to: &fixture.database, now: Self.later))
        #expect(Self.text(fixture.database.entry(fixture.entry), "Title") == "edited in the bin")
    }

    @Test("A new entry for a group now in the bin, or for the bin itself, is refused")
    func newEntryInRecycleBin() throws {
        var fixture = Self.fixture()
        var draft = EntryDraft(newEntryIn: fixture.group, of: fixture.database)
        draft.title.text = "new"
        #expect(try fixture.database.deleteGroup(fixture.group, recycleBinName: "Bin", now: Self.now) == .recycled)
        let before = ModelDump.text(fixture.database)
        #expect(throws: EntryDraftError.inRecycleBin(fixture.group)) {
            try draft.apply(to: &fixture.database, now: Self.later)
        }
        let bin = try #require(fixture.database.meta.recycleBinUUID)
        var intoBin = EntryDraft(newEntryIn: bin, of: fixture.database)
        intoBin.title.text = "new"
        #expect(throws: EntryDraftError.inRecycleBin(bin)) {
            try intoBin.apply(to: &fixture.database, now: Self.later)
        }
        #expect(ModelDump.text(fixture.database) == before)
    }
}
