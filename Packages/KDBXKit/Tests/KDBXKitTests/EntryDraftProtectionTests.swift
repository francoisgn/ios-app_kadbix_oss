// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit
import Testing

/// LOT-040 part 1: protection, new entries and what a draft keeps (docs/lots/LOT-040-edit-screens.md, KDBX-NOTES G26).
@Suite("Entry draft: protection, new entries, preservation")
struct EntryDraftProtectionTests {
    typealias Base = EntryDraftTests
    static let earlier = Base.earlier
    static let now = Base.now
    static let later = Base.later
    static let expiry = Base.expiry

    static func fixture(meta: Meta = Meta()) -> Base.Fixture { Base.fixture(meta: meta) }
    static func saved(_ database: Database) throws -> Database { try Base.saved(database) }
    static func text(_ entry: Entry?, _ key: String) -> String? { Base.text(entry, key) }
    static func flag(_ entry: Entry?, _ key: String) -> String { Base.flag(entry, key) }

    // MARK: Protection

    @Test("A new entry's standard fields follow Meta/MemoryProtection; the password is protected when it is absent")
    func newEntryProtection() throws {
        let absent = EntryDraft(newEntryIn: UUID(), of: Self.fixture().database)
        #expect([absent.title, absent.userName, absent.password, absent.url, absent.notes].map(\.isProtected)
                == [false, false, true, false, false])
        var meta = Meta()
        meta.memoryProtection = MemoryProtection(protectTitle: true, protectUserName: false, protectPassword: false,
                                                 protectURL: true, protectNotes: nil)
        let set = EntryDraft(newEntryIn: UUID(), of: Self.fixture(meta: meta).database)
        #expect([set.title, set.userName, set.password, set.url, set.notes].map(\.isProtected)
                == [true, false, false, true, false])
    }

    @Test("A standard field the entry lacks takes the vault's protection when it is filled")
    func addedStandardFieldProtection() throws {
        var fixture = Self.fixture()
        var entry = try #require(fixture.database.entry(fixture.entry))
        entry.fields.removeAll { $0.key == "Password" || $0.key == "URL" }
        try fixture.database.update(entry, now: Self.earlier)
        var draft = try #require(EntryDraft(editing: fixture.entry, in: fixture.database))
        #expect(draft.password == .init(text: "", isProtected: true))
        draft.password.text = "pw"
        try draft.apply(to: &fixture.database, now: Self.now)
        let stored = try #require(fixture.database.entry(fixture.entry))
        #expect(stored.fields.map(\.key) == ["Title", "UserName", "Notes", "PIN", "Account", "Password"])
        #expect(Self.flag(stored, "Password") == "protected")
    }

    @Test("Protection flags survive a save, and a protection toggle alone is an edit")
    func protectionThroughSave() throws {
        var fixture = Self.fixture()
        var draft = try #require(EntryDraft(editing: fixture.entry, in: fixture.database))
        draft.customFields[0].isProtected = false
        draft.customFields[1].isProtected = true
        draft.url.isProtected = true
        #expect(draft.hasChanges)
        try draft.apply(to: &fixture.database, now: Self.now)
        let entry = try #require(try Self.saved(fixture.database).entry(fixture.entry))
        #expect(Self.flag(entry, "PIN") == "plain")
        #expect(Self.flag(entry, "Account") == "protected")
        #expect(Self.flag(entry, "URL") == "protected")
        #expect(Self.flag(entry, "Password") == "protected")
        #expect(Self.text(entry, "PIN") == "1234")
        #expect(Self.text(entry, "Account") == "42")
        #expect(Self.flag(entry.history.first, "PIN") == "protected")
    }

    @Test("A protected value that is not UTF-8 stays byte for byte unless edited, and cannot be made plain")
    func nonTextValue() throws {
        var fixture = Self.fixture()
        var entry = try #require(fixture.database.entry(fixture.entry))
        entry.fields.append(EntryField(key: "Raw", value: .protected(SecretBytes([0xFF, 0xFE, 0x00]))))
        try fixture.database.update(entry, now: Self.earlier)
        var draft = try #require(EntryDraft(editing: fixture.entry, in: fixture.database))
        let raw = try #require(draft.customFields.firstIndex { $0.key == "Raw" })
        #expect(draft.customFields[raw].text.isEmpty)
        #expect(draft.customFields[raw].isNotText)
        #expect(!draft.hasChanges)
        draft.title.text = "edited"
        try draft.apply(to: &fixture.database, now: Self.now)
        let stored = try #require(fixture.database.entry(fixture.entry)?.field("Raw")?.value)
        guard case .protected(let secret) = stored else { Issue.record("not protected"); return }
        #expect(secret.bytes == [0xFF, 0xFE, 0x00])

        var plain = try #require(EntryDraft(editing: fixture.entry, in: fixture.database))
        plain.customFields[raw].isProtected = false
        #expect(plain.validate() == [.notText(.custom(plain.customFields[raw].id))])
        plain.customFields[raw].replace(with: "now text")
        #expect(!plain.customFields[raw].isNotText)
        #expect(plain.validate().isEmpty)

        // Cleared: setting the text, even to "", replaces the bytes.
        var cleared = try #require(EntryDraft(editing: fixture.entry, in: fixture.database))
        // A binding writing the same empty text back keeps the bytes; only `clear()` replaces them.
        cleared.customFields[raw].text = ""
        #expect(cleared.customFields[raw].isNotText)
        #expect(!cleared.hasChanges)
        // Text set without `replace(with:)` is refused, not silently dropped.
        cleared.customFields[raw].text = "typed"
        #expect(cleared.validate() == [.notText(.custom(cleared.customFields[raw].id))])
        cleared.customFields[raw].clear()
        #expect(!cleared.customFields[raw].isNotText)
        #expect(cleared.validate().isEmpty)
        #expect(cleared.hasChanges)
        try cleared.apply(to: &fixture.database, now: Self.later)
        #expect(fixture.database.entry(fixture.entry)?.field("Raw")?.value.text == "")
        #expect(Self.flag(fixture.database.entry(fixture.entry), "Raw") == "protected")
    }

    @Test("A standard value that is not UTF-8 is flagged, cannot be made plain, and can be cleared")
    func nonTextStandardValue() throws {
        var fixture = Self.fixture()
        var entry = try #require(fixture.database.entry(fixture.entry))
        entry.fields[2] = EntryField(key: "Password", value: .protected(SecretBytes([0xFF, 0xFE])))
        try fixture.database.update(entry, now: Self.earlier)
        var draft = try #require(EntryDraft(editing: fixture.entry, in: fixture.database))
        #expect(draft.password.isNotText)
        #expect(draft.password.text.isEmpty)
        #expect(!draft.hasChanges)
        draft.password.isProtected = false
        #expect(draft.validate() == [.notText(.standard(.password))])
        draft.password.isProtected = true
        draft.password.text = ""
        #expect(draft.password.isNotText)
        #expect(!draft.hasChanges)
        draft.password.clear()
        #expect(!draft.password.isNotText)
        #expect(draft.hasChanges)
        try draft.apply(to: &fixture.database, now: Self.now)
        #expect(fixture.database.entry(fixture.entry)?.field("Password")?.value.text == "")
    }

    @Test("A copy of a field that is not text is refused: its bytes would be lost")
    func copiedNonTextField() throws {
        var fixture = Self.fixture()
        var entry = try #require(fixture.database.entry(fixture.entry))
        entry.fields.append(EntryField(key: "Raw", value: .protected(SecretBytes([0xFF]))))
        try fixture.database.update(entry, now: Self.earlier)
        var draft = try #require(EntryDraft(editing: fixture.entry, in: fixture.database))
        var copy = try #require(draft.customFields.last)
        copy.key = "Raw 2"
        draft.customFields.append(copy)
        #expect(draft.validate() == [.notText(.custom(copy.id))])
    }

    // MARK: New entry

    @Test("A new entry in a group: the five standard fields, the default user name, times, and added once")
    func newEntry() throws {
        var meta = Meta()
        meta.defaultUserName = "bob"
        var fixture = Self.fixture(meta: meta)
        var draft = EntryDraft(newEntryIn: fixture.group, of: fixture.database)
        guard case .new(fixture.group, let uuid) = draft.target else { Issue.record("not new"); return }
        #expect(draft.userName.text == "bob")
        #expect(!draft.hasChanges)
        draft.title.text = "Bank"
        draft.password.text = "s3cret"
        draft.customFields.append(.init(key: "IBAN", text: "FR76", isProtected: true))
        draft.tags = ["money"]
        draft.expires = true
        draft.expiryTime = Self.expiry
        #expect(draft.hasChanges)
        #expect(try draft.apply(to: &fixture.database, now: Self.now))
        #expect(throws: EntryDraftError.edit(.uuidInUse(uuid))) { try draft.apply(to: &fixture.database, now: Self.now) }

        let reopened = try Self.saved(fixture.database)
        let entry = try #require(reopened.entry(uuid))
        #expect(reopened.parent(ofEntry: uuid) == fixture.group)
        #expect(entry.fields.map(\.key) == ["Title", "UserName", "Password", "URL", "Notes", "IBAN"])
        #expect(entry.fields.map { $0.value.text ?? "?" } == ["Bank", "bob", "s3cret", "", "", "FR76"])
        #expect(entry.fields.map(\.value.isProtected) == [false, false, true, false, false, true])
        #expect(entry.tagList == ["money"])
        #expect(entry.history.isEmpty)
        #expect(entry.times?.creation == Self.now)
        #expect(entry.times?.lastModification == Self.now)
        #expect(entry.times?.lastAccess == Self.now)
        #expect(entry.times?.locationChanged == Self.now)
        #expect(entry.times?.expires == true)
        #expect(entry.times?.expiry == Self.expiry)
    }

    @Test("An invalid new entry is refused and nothing is added")
    func newEntryInvalid() throws {
        var fixture = Self.fixture()
        let before = ModelDump.text(fixture.database)
        var draft = EntryDraft(newEntryIn: fixture.group, of: fixture.database)
        draft.title.text = "x"
        draft.expires = true
        #expect(throws: EntryDraftError.invalid([.expiryWithoutDate])) {
            try draft.apply(to: &fixture.database, now: Self.now)
        }
        #expect(ModelDump.text(fixture.database) == before)
    }

    @Test("A new entry in a group that is not in the tree is refused")
    func newEntryUnknownGroup() throws {
        var fixture = Self.fixture()
        let missing = UUID()
        let draft = EntryDraft(newEntryIn: missing, of: fixture.database)
        #expect(throws: EntryDraftError.edit(.unknownGroup(missing))) {
            try draft.apply(to: &fixture.database, now: Self.now)
        }
    }

    // MARK: Preservation

    @Test("What the draft does not edit is kept: unknown XML, icon, attachments, auto-type, custom data, history")
    func unknownPreserved() throws {
        var fixture = Self.fixture()
        var entry = try #require(fixture.database.entry(fixture.entry))
        let plugin = XMLFragment(name: "FuturePlugin", attributes: [XMLAttribute(name: "v", value: "1")],
                                 content: [.text("kept")])
        entry.unknown.elements = [UnknownXMLElement(container: "", position: 99, fragment: plugin)]
        entry.unknown.attributes = [UnknownXMLAttribute(element: "", name: "Future", value: "yes")]
        entry.fields[0].unknown.attributes = [UnknownXMLAttribute(element: "Value", name: "Hint", value: "t")]
        entry.fields[5].unknown.attributes = [UnknownXMLAttribute(element: "Key", name: "Hint", value: "pin")]
        entry.iconID = 12
        entry.foregroundColor = "#FF0000"
        entry.qualityCheck = false
        entry.autoType = AutoType(enabled: true, defaultSequence: "{USERNAME}{TAB}{PASSWORD}{ENTER}")
        entry.customData = [CustomDataItem(key: "plugin", value: "data")]
        entry.binaries = [EntryBinary(key: "note.txt", ref: fixture.database.attachmentReference([1, 2, 3],
                                                                                              protectInMemory: false))]
        try fixture.database.update(entry, now: Self.earlier)

        var draft = try #require(EntryDraft(editing: fixture.entry, in: fixture.database))
        draft.title.text = "Renamed"
        draft.customFields[0].key = "Card PIN"
        try draft.apply(to: &fixture.database, now: Self.now)
        let stored = try #require(try Self.saved(fixture.database).entry(fixture.entry))
        #expect(stored.unknown.elements.map(\.fragment.name) == ["FuturePlugin"])
        #expect(stored.unknown.attributes == [UnknownXMLAttribute(element: "", name: "Future", value: "yes")])
        #expect(stored.fields[0].unknown.attributes == [UnknownXMLAttribute(element: "Value", name: "Hint", value: "t")])
        #expect(stored.fields[5].key == "Card PIN")
        #expect(stored.fields[5].unknown.attributes == [UnknownXMLAttribute(element: "Key", name: "Hint", value: "pin")])
        #expect(stored.iconID == 12)
        #expect(stored.foregroundColor == "#FF0000")
        #expect(stored.qualityCheck == false)
        #expect(stored.autoType?.defaultSequence == "{USERNAME}{TAB}{PASSWORD}{ENTER}")
        #expect(stored.customData.map(\.key) == ["plugin"])
        #expect(stored.binaries.map(\.key) == ["note.txt"])
        #expect(stored.history.count == 2)
        #expect(Self.text(stored, "Title") == "Renamed")
    }
}
