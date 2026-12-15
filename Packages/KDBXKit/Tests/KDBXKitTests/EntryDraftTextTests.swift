// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit
import Testing

/// LOT-040 part 1: text in a draft (docs/lots/LOT-040-edit-screens.md): changes decided on UTF-8 bytes, characters
/// the writer refuses, keys with spaces, tag normalisation, fields carried between drafts.
@Suite("Entry draft: text, keys and fields")
struct EntryDraftTextTests {
    typealias Base = EntryDraftTests
    static let earlier = Base.earlier
    static let now = Base.now

    static func fixture(meta: Meta = Meta()) -> Base.Fixture { Base.fixture(meta: meta) }
    static func text(_ entry: Entry?, _ key: String) -> String? { Base.text(entry, key) }

    static let nfc = "caf\u{E9}"
    static let nfd = "cafe\u{301}"

    @Test("A value or key retyped in another Unicode normal form is a change, written as typed")
    func normalForms() throws {
        var fixture = Self.fixture()
        var entry = try #require(fixture.database.entry(fixture.entry))
        entry.fields[2] = EntryField(key: "Password", value: .secret(Self.nfd))
        entry.fields[6] = EntryField(key: Self.nfd, value: .plain("42"))
        entry.tags = Self.nfd
        try fixture.database.update(entry, now: Self.earlier)
        var draft = try #require(EntryDraft(editing: fixture.entry, in: fixture.database))
        #expect(draft.password.text == Self.nfc)  // canonically equal: what `String ==` would miss
        draft.password.text = Self.nfc
        #expect(draft.hasChanges)
        try draft.apply(to: &fixture.database, now: Self.now)
        let stored = try #require(fixture.database.entry(fixture.entry))
        #expect(stored.field("Password")?.value.text.map { Array($0.utf8) } == Array(Self.nfc.utf8))

        var rename = try #require(EntryDraft(editing: fixture.entry, in: fixture.database))
        rename.customFields[1].key = Self.nfc
        #expect(rename.hasChanges)
        #expect(rename.validate().isEmpty)
        var tags = try #require(EntryDraft(editing: fixture.entry, in: fixture.database))
        tags.tags = [Self.nfc]
        #expect(tags.hasChanges)
    }

    @Test("A key renamed only in normal form is a change the draft checks: it collides with a canonically equal key")
    func normalFormRenameChecked() throws {
        var fixture = Self.fixture()
        var entry = try #require(fixture.database.entry(fixture.entry))
        entry.fields += [EntryField(key: Self.nfc, value: .plain("1")), EntryField(key: Self.nfd, value: .plain("2"))]
        try fixture.database.update(entry, now: Self.earlier)
        var draft = try #require(EntryDraft(editing: fixture.entry, in: fixture.database))
        #expect(draft.validate().isEmpty)  // repeated as read
        draft.customFields[3].key = Self.nfc
        #expect(draft.validate() == [.duplicateKey(draft.customFields[3].id)])
    }

    @Test("Stored tags that repeat in another normal form are no change, and apply writes nothing")
    func normalFormTagsUntouched() throws {
        var fixture = Self.fixture()
        var entry = try #require(fixture.database.entry(fixture.entry))
        entry.tags = Self.nfc + ";" + Self.nfd
        try fixture.database.update(entry, now: Self.earlier)
        let draft = try #require(EntryDraft(editing: fixture.entry, in: fixture.database))
        #expect(!draft.hasChanges)
        #expect(try !draft.apply(to: &fixture.database, now: Self.now))
        let stored = try #require(fixture.database.entry(fixture.entry))
        #expect(Array(stored.tags.utf8) == Array((Self.nfc + ";" + Self.nfd).utf8))
        #expect(stored.history.count == 1)
    }

    @Test("Values compare by bytes: an NFC and an NFD value are different values")
    func valueEquality() {
        #expect(EntryDraft.Value(text: Self.nfc, isProtected: false) != EntryDraft.Value(text: Self.nfd, isProtected: false))
        #expect(EntryDraft.Value(text: Self.nfc, isProtected: false) == EntryDraft.Value(text: Self.nfc, isProtected: false))
        #expect(EntryDraft.Value(text: "a", isProtected: false) != EntryDraft.Value(text: "a", isProtected: true))
    }

    @Test("Keys that differ only in normal form are one key, as Entry.field finds keys: the second is a duplicate")
    func normalFormKeysCollide() throws {
        let fixture = Self.fixture()
        var draft = try #require(EntryDraft(editing: fixture.entry, in: fixture.database))
        draft.customFields.append(.init(key: Self.nfc, text: "1", isProtected: false))
        draft.customFields.append(.init(key: Self.nfd, text: "2", isProtected: false))
        #expect(draft.validate() == [.duplicateKey(draft.customFields[2].id), .duplicateKey(draft.customFields[3].id)])
    }

    @Test("Characters the writer refuses are issues on their field; tab, LF and CR, and protected values, are not")
    func unwritableCharacters() throws {
        var fixture = Self.fixture()
        var draft = try #require(EntryDraft(editing: fixture.entry, in: fixture.database))
        draft.title.text = "a\u{0}b"
        draft.url.text = "a\u{FFFE}b"
        draft.password.text = "a\u{1}b"
        draft.customFields[0].key = "k\u{1}y"
        draft.customFields[1].text = "v\u{FFFF}"
        draft.tags = ["ok", "t\u{1}"]
        let ids = draft.customFields.map(\.id)
        #expect(draft.validate() == [
            .unwritableCharacter(.standard(.title)), .unwritableCharacter(.standard(.url)),
            .unwritableKey(ids[0]), .unwritableCharacter(.custom(ids[1])), .unwritableTag("t\u{1}")
        ])
        draft.customFields[1].isProtected = true
        #expect(!draft.validate().contains(.unwritableCharacter(.custom(ids[1]))))

        var fine = try #require(EntryDraft(editing: fixture.entry, in: fixture.database))
        fine.title.text = "a\r\nb\tc\rd"
        fine.password.text = "a\u{1}b"
        #expect(fine.validate().isEmpty)
        try fine.apply(to: &fixture.database, now: Self.now)
        let reopened = try #require(try Base.saved(fixture.database).entry(fixture.entry))
        #expect(Self.text(reopened, "Title").map { Array($0.utf8) } == Array("a\r\nb\tc\rd".utf8))
        #expect(Self.text(reopened, "Password") == "a\u{1}b")
    }

    @Test("A key the draft adds or renames with leading or trailing spaces is refused, not trimmed")
    func untrimmedKeys() throws {
        let fixture = Self.fixture()
        var draft = try #require(EntryDraft(editing: fixture.entry, in: fixture.database))
        draft.customFields.append(.init(key: " PIN", text: "x", isProtected: false))
        draft.customFields.append(.init(key: "Title ", text: "x", isProtected: false))
        draft.customFields.append(.init(key: "Note\n", text: "x", isProtected: false))
        let ids = draft.customFields.map(\.id)
        #expect(draft.validate() == [.untrimmedKey(ids[2]), .untrimmedKey(ids[3]), .untrimmedKey(ids[4])])
    }

    @Test("Tags are compared after the stored normalisation: spaces, separators and repeats are no change")
    func tagNormalisation() throws {
        let fixture = Self.fixture()
        var draft = try #require(EntryDraft(editing: fixture.entry, in: fixture.database))
        draft.tags = [" web ", "sample;web", ""]
        #expect(!draft.hasChanges)
        draft.tags = ["web;sample;new"]
        #expect(draft.hasChanges)
    }

    @Test("A field carried from an old draft into a fresh one counts as added, whatever its old place")
    func fieldFromOtherDraft() throws {
        var fixture = Self.fixture()
        var old = try #require(EntryDraft(editing: fixture.entry, in: fixture.database))
        old.customFields[1].text = "user typed 43"
        var other = try #require(EntryDraft(editing: fixture.entry, in: fixture.database))
        other.customFields.remove(at: 0)
        try other.apply(to: &fixture.database, now: Self.now)
        #expect(throws: EntryDraftError.entryChanged(fixture.entry)) { try old.apply(to: &fixture.database, now: Self.now) }

        // The reload: the stored entry has one field less than the old draft's base.
        var fresh = try #require(EntryDraft(editing: fixture.entry, in: fixture.database))
        fresh.customFields = [old.customFields[1]]
        #expect(fresh.validate().isEmpty)
        try fresh.apply(to: &fixture.database, now: Self.now)
        let stored = try #require(fixture.database.entry(fixture.entry))
        #expect(stored.fields.map(\.key) == ["Title", "UserName", "Password", "URL", "Notes", "Account"])
        #expect(Self.text(stored, "Account") == "user typed 43")
    }

    @Test("A field of another entry's draft never edits a field of this entry at the same place")
    func fieldFromOtherEntry() throws {
        var fixture = Self.fixture()
        let first = try #require(EntryDraft(editing: fixture.entry, in: fixture.database))
        let second = Entry(fields: ["Title", "c1", "c2", "c3", "c4", "c5", "c6"].map {
            EntryField(key: $0, value: .plain("v-" + $0))
        })
        try fixture.database.add(second, to: fixture.group, now: Self.now)
        var draft = try #require(EntryDraft(editing: second.uuid, in: fixture.database))
        draft.customFields.append(first.customFields[0])
        try draft.apply(to: &fixture.database, now: Self.now)
        let stored = try #require(fixture.database.entry(second.uuid))
        #expect(stored.fields.map(\.key) == ["Title", "c1", "c2", "c3", "c4", "c5", "c6", "PIN"])
        #expect(Self.text(stored, "c5") == "v-c5")
        #expect(Self.text(stored, "PIN") == "1234")
    }
}
