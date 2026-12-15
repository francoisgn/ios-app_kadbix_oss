// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit
import Testing

/// LOT-040 part 1: the engine draft of an entry edit (docs/lots/LOT-040-edit-screens.md). A draft is built from an
/// entry, or blank for a new entry, edited as plain values, checked, then applied through the LOT-014 edits.
@Suite("Entry draft")
struct EntryDraftTests {
    static let earlier = DatabaseEditTests.earlier
    static let now = DatabaseEditTests.now
    static let later = DatabaseEditTests.later
    static let expiry = KDBXTimestamp(secondsSinceYearOne: 64_000_000_000)

    /// Root ─┬─ A ─── entry "login" (five standard fields, a protected and a plain custom field, tags, times)
    ///       └─ entry "r1"
    struct Fixture {
        var database: Database
        let root: UUID, group: UUID, entry: UUID
    }

    static func fixture(meta: Meta = Meta()) -> Fixture {
        var tree = DatabaseEditTests.tree(meta: meta)
        var entry = Entry(uuid: UUID(), fields: [
            EntryField(key: "Title", value: .plain("Login")),
            EntryField(key: "UserName", value: .plain("alice")),
            EntryField(key: "Password", value: .secret("old-pw")),
            EntryField(key: "URL", value: .plain("https://example.invalid")),
            EntryField(key: "Notes", value: .plain("")),
            EntryField(key: "PIN", value: .secret("1234")),
            EntryField(key: "Account", value: .plain("42"))
        ])
        entry.tags = "web,sample"
        entry.times = Times(creation: earlier, lastModification: earlier, lastAccess: earlier, usageCount: 7,
                            locationChanged: earlier)
        try? tree.database.add(entry, to: tree.groupA, now: earlier)
        return Fixture(database: tree.database, root: tree.root, group: tree.groupA, entry: entry.uuid)
    }

    static func saved(_ database: Database) throws -> Database {
        try DatabaseEditPoolTests.saved(database)
    }

    static func text(_ entry: Entry?, _ key: String) -> String? { entry?.field(key)?.value.text }
    /// "protected", "plain" or "absent", for the field with this key.
    static func flag(_ entry: Entry?, _ key: String) -> String {
        guard let value = entry?.field(key)?.value else { return "absent" }
        return value.isProtected ? "protected" : "plain"
    }

    // MARK: Building

    @Test("A draft of an entry holds its standard fields, custom fields, tags and expiry, with no change")
    func draftOfEntry() throws {
        var fixture = Self.fixture()
        var expiring = try #require(fixture.database.entry(fixture.entry))
        expiring.times?.expires = true
        expiring.times?.expiry = Self.expiry
        try fixture.database.update(expiring, now: Self.earlier)
        let draft = try #require(EntryDraft(editing: fixture.entry, in: fixture.database))
        #expect(draft.target == .existing(fixture.entry))
        #expect(draft.title == .init(text: "Login", isProtected: false))
        #expect(draft.userName.text == "alice")
        #expect(draft.password == .init(text: "old-pw", isProtected: true))
        #expect(draft.url.text == "https://example.invalid")
        #expect(draft.notes.text.isEmpty)
        #expect(draft.customFields.map(\.key) == ["PIN", "Account"])
        #expect(draft.customFields.map(\.text) == ["1234", "42"])
        #expect(draft.customFields.map(\.isProtected) == [true, false])
        #expect(draft.tags == ["web", "sample"])
        #expect(draft.expires)
        #expect(draft.expiryTime == Self.expiry)
        #expect(!draft.hasChanges)
        #expect(draft.validate().isEmpty)
        #expect(EntryDraft(editing: UUID(), in: fixture.database) == nil)
    }

    // MARK: Round trip

    @Test("Draft, apply, save, reopen: every edited field comes back, with its protection")
    func roundTrip() throws {
        var fixture = Self.fixture()
        var draft = try #require(EntryDraft(editing: fixture.entry, in: fixture.database))
        draft.title.text = "Login 2"
        draft.password.text = "new-pw"
        draft.notes.text = "line 1\nline 2 é 🔐"
        draft.userName.isProtected = true
        let pin = try #require(draft.customFields.firstIndex { $0.key == "PIN" })
        draft.customFields[pin].key = "Card PIN"
        draft.customFields[pin].text = "9999"
        draft.customFields.removeAll { $0.key == "Account" }
        draft.customFields.append(.init(key: "Recovery", text: "RC-1", isProtected: true))
        draft.customFields.append(.init(key: "Hint", text: "blue", isProtected: false))
        draft.tags = ["work", "web", "work", " "]
        draft.expires = true
        draft.expiryTime = Self.expiry
        #expect(draft.hasChanges)

        #expect(try draft.apply(to: &fixture.database, now: Self.now))
        let reopened = try Self.saved(fixture.database)
        let entry = try #require(reopened.entry(fixture.entry))
        #expect(entry.fields.map(\.key) == ["Title", "UserName", "Password", "URL", "Notes", "Card PIN", "Recovery", "Hint"])
        #expect(Self.text(entry, "Title") == "Login 2")
        #expect(Self.text(entry, "Password") == "new-pw")
        #expect(Self.text(entry, "Notes") == "line 1\nline 2 é 🔐")
        #expect(Self.text(entry, "Card PIN") == "9999")
        #expect(Self.text(entry, "Recovery") == "RC-1")
        #expect(Self.text(entry, "Hint") == "blue")
        #expect(entry.fields.map(\.value.isProtected) == [false, true, true, false, false, true, true, false])
        #expect(entry.tagList == ["work", "web"])
        #expect(entry.times?.expires == true)
        #expect(entry.times?.expiry == Self.expiry)
        #expect(reopened.parent(ofEntry: fixture.entry) == fixture.group)

        let again = try #require(EntryDraft(editing: fixture.entry, in: reopened))
        #expect(!again.hasChanges)
        #expect(again.customFields.map(\.key) == ["Card PIN", "Recovery", "Hint"])
    }

    // MARK: Times and history

    @Test("Applying an edit snapshots the stored state into the history and sets the modification time only")
    func historyOnEdit() throws {
        var fixture = Self.fixture()
        var draft = try #require(EntryDraft(editing: fixture.entry, in: fixture.database))
        draft.password.text = "new-pw"
        try draft.apply(to: &fixture.database, now: Self.now)
        let entry = try #require(fixture.database.entry(fixture.entry))
        #expect(entry.history.count == 1)
        #expect(Self.text(entry.history.first, "Password") == "old-pw")
        #expect(Self.flag(entry.history.first, "Password") == "protected")
        #expect(entry.times?.lastModification == Self.now)
        #expect(entry.times?.creation == Self.earlier)
        // XSD `TTimes/LastAccessTime`: an access is not a database change; an edit leaves it and the usage count.
        #expect(entry.times?.lastAccess == Self.earlier)
        #expect(entry.times?.usageCount == 7)
        #expect(entry.times?.locationChanged == Self.earlier)
    }

    @Test("The vault's history limits apply to a draft's edits")
    func historyLimits() throws {
        var meta = Meta()
        meta.historyMaxItems = 2
        var fixture = Self.fixture(meta: meta)
        for (step, password) in ["pw-1", "pw-2", "pw-3"].enumerated() {
            var draft = try #require(EntryDraft(editing: fixture.entry, in: fixture.database))
            draft.password.text = password
            try draft.apply(to: &fixture.database,
                            now: KDBXTimestamp(secondsSinceYearOne: Self.now.secondsSinceYearOne + Int64(step)))
        }
        let entry = try #require(fixture.database.entry(fixture.entry))
        #expect(entry.history.map { Self.text($0, "Password") } == ["pw-1", "pw-2"])
        #expect(Self.text(entry, "Password") == "pw-3")
    }

    @Test("A draft with no change, or changed and set back, applies nothing: no history, no new time")
    func noChangeNoHistory() throws {
        var fixture = Self.fixture()
        var draft = try #require(EntryDraft(editing: fixture.entry, in: fixture.database))
        #expect(try !draft.apply(to: &fixture.database, now: Self.now))
        draft.title.text = "Other"
        draft.tags = ["x"]
        draft.customFields[0].isProtected = false
        draft.expires = true
        draft.expiryTime = Self.expiry
        #expect(draft.hasChanges)
        draft.title.text = "Login"
        draft.tags = ["sample", "web", "web"].reversed()
        draft.customFields[0].isProtected = true
        draft.expires = false
        draft.expiryTime = nil
        #expect(!draft.hasChanges)
        #expect(try !draft.apply(to: &fixture.database, now: Self.now))
        let entry = try #require(fixture.database.entry(fixture.entry))
        #expect(entry.history.isEmpty)
        #expect(entry.times?.lastModification == Self.earlier)
        #expect(entry.tags == "web,sample")
    }

    @Test("A tag list in another order or with ',' is the same list: only a different list is a change")
    func tagChanges() throws {
        let fixture = Self.fixture()
        var draft = try #require(EntryDraft(editing: fixture.entry, in: fixture.database))
        draft.tags = ["sample", "web", "sample"]
        #expect(!draft.hasChanges)
        draft.tags = ["web"]
        #expect(draft.hasChanges)
    }

    @Test("Clearing the expiry flag keeps the stored date; setting it again is a change")
    func expiryChanges() throws {
        var fixture = Self.fixture()
        var draft = try #require(EntryDraft(editing: fixture.entry, in: fixture.database))
        draft.expires = true
        draft.expiryTime = Self.expiry
        try draft.apply(to: &fixture.database, now: Self.now)
        var off = try #require(EntryDraft(editing: fixture.entry, in: fixture.database))
        off.expires = false
        #expect(off.hasChanges)
        try off.apply(to: &fixture.database, now: Self.later)
        let entry = try #require(fixture.database.entry(fixture.entry))
        #expect(entry.times?.expires == false)
        #expect(entry.times?.expiry == Self.expiry)
    }

    // MARK: Validation

    @Test("Custom keys: empty, a standard name, or a key another field has are refused, and nothing is applied")
    func validation() throws {
        var fixture = Self.fixture()
        let before = ModelDump.text(fixture.database)
        var draft = try #require(EntryDraft(editing: fixture.entry, in: fixture.database))
        draft.customFields[0].key = "Account"
        draft.customFields.append(.init(key: "Password", text: "x", isProtected: false))
        draft.customFields.append(.init(key: "  ", text: "x", isProtected: false))
        draft.customFields.append(.init(key: "New", text: "1", isProtected: false))
        draft.customFields.append(.init(key: "New", text: "2", isProtected: false))
        draft.expires = true
        draft.expiryTime = nil
        let ids = draft.customFields.map(\.id)
        let issues = draft.validate()
        #expect(issues == [
            .duplicateKey(ids[0]), .reservedKey(ids[2]), .emptyKey(ids[3]), .duplicateKey(ids[4]), .duplicateKey(ids[5]),
            .expiryWithoutDate
        ])
        #expect(throws: EntryDraftError.invalid(issues)) { try draft.apply(to: &fixture.database, now: Self.now) }
        #expect(ModelDump.text(fixture.database) == before)
    }

    @Test("Keys the file already repeats stay as read; only a key the draft changes or adds is checked")
    func repeatedKeysFromFile() throws {
        var fixture = Self.fixture()
        var entry = try #require(fixture.database.entry(fixture.entry))
        entry.fields += [EntryField(key: "Title", value: .plain("second title")), EntryField(key: "PIN", value: .plain("0"))]
        try fixture.database.update(entry, now: Self.earlier)
        var draft = try #require(EntryDraft(editing: fixture.entry, in: fixture.database))
        #expect(draft.title.text == "Login")
        #expect(draft.customFields.map(\.key) == ["PIN", "Account", "Title", "PIN"])
        #expect(draft.validate().isEmpty)
        draft.notes.text = "edited"
        try draft.apply(to: &fixture.database, now: Self.now)
        let stored = try #require(fixture.database.entry(fixture.entry))
        #expect(stored.fields.map(\.key) == ["Title", "UserName", "Password", "URL", "Notes", "PIN", "Account", "Title", "PIN"])
        #expect(stored.fields[7].value.text == "second title")
        draft = try #require(EntryDraft(editing: fixture.entry, in: fixture.database))
        draft.customFields[3].key = "PIN 2"
        draft.customFields[3].key = "PIN"
        #expect(draft.validate().isEmpty)
        draft.customFields[1].key = "PIN"
        #expect(draft.validate() == [.duplicateKey(draft.customFields[1].id)])
    }

    @Test("A copy of a stored field is a new field: its repeated key is refused")
    func copiedField() throws {
        var fixture = Self.fixture()
        var draft = try #require(EntryDraft(editing: fixture.entry, in: fixture.database))
        draft.customFields.append(draft.customFields[0])
        #expect(draft.validate() == [.duplicateKey(draft.customFields[0].id)])
        draft.customFields[2].key = "PIN copy"
        #expect(draft.validate().isEmpty)
        try draft.apply(to: &fixture.database, now: Self.now)
        let stored = try #require(fixture.database.entry(fixture.entry))
        #expect(stored.fields.map(\.key) == ["Title", "UserName", "Password", "URL", "Notes", "PIN", "Account", "PIN copy"])
        #expect(Self.text(stored, "PIN copy") == "1234")
    }
}
