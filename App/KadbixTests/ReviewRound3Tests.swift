// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit
import Testing
@testable import Kadbix

/// Review of #211 (CodeRabbit): a file that repeats a group's or an entry's UUID stays readable everywhere and is
/// never edited through the wrong object; tags compare as the group stores them; a stored expiry the picker cannot
/// show does not crash the editor.
@MainActor
@Suite("Repeated UUIDs, tags, expiry edges", .timeLimit(.minutes(1)))
struct ReviewRound3Tests {
    /// Root ─┬─ G1 (shared UUID) ─┬─ "Hidden" (unique UUID)
    ///       │                     └─ Nested (unique UUID)
    ///       ├─ G2 (shared UUID)
    ///       ├─ "Twin A" (twin UUID)
    ///       └─ "Twin B" (twin UUID)
    struct Fixture {
        let session: VaultSession
        let sandbox: VaultsModelTests.Sandbox
        let sharedGroup: UUID, nested: UUID, hidden: UUID, twin: UUID
    }

    static func fixture() async throws -> Fixture {
        var database = try EntryDetailTests.database()
        let shared = UUID(), twin = UUID()
        let hidden = Entry(fields: [EntryField(key: "Title", value: .plain("Hidden"))])
        var first = Group(name: "G1")
        first.uuid = shared
        first.entries = [hidden]
        let nested = Group(name: "Nested")
        first.groups = [nested]
        var second = Group(name: "G2")
        second.uuid = shared
        database.root.groups += [first, second]
        for title in ["Twin A", "Twin B"] {
            var entry = Entry(fields: [EntryField(key: "Title", value: .plain(title))])
            entry.uuid = twin
            database.root.entries.append(entry)
        }
        let opened = database
        let sandbox = try VaultsModelTests.Sandbox()
        let unlock = UnlockModel { _, _ in .success(.inMemory(opened)) }
        let session = VaultSession(vaults: VaultsModelTests.patient(sandbox.store), unlock: unlock)
        session.picked(try sandbox.file("A.kdbx"))
        await VaultSessionTests.unlockAndWait(session)
        return Fixture(session: session, sandbox: sandbox, sharedGroup: shared, nested: nested.uuid, hidden: hidden.uuid, twin: twin)
    }

    @Test("An entry below a group whose UUID repeats is still shown; it is not offered for editing")
    func entryBelowRepeatedGroup() async throws {
        let fixture = try await Self.fixture()
        #expect(fixture.session.entryDetail(fixture.hidden)?.title == "Hidden")
        #expect(!fixture.session.canEditEntry(fixture.hidden))
    }

    @Test("A repeated group UUID, and a group below it: no new entry, no group editor; nothing lands in another group")
    func repeatedGroupIsReadOnly() async throws {
        let fixture = try await Self.fixture()
        let unlock = fixture.session.unlock
        for group in [fixture.sharedGroup, fixture.nested] {
            #expect(unlock.uneditableUUIDs.contains(group))
            #expect(!unlock.isEditable(group), "its menu says why instead of offering an edit that misses")
            fixture.session.newEntry(in: group)
            #expect(fixture.session.editor == nil)
            fixture.session.editGroup(group)
            #expect(fixture.session.editor == nil)
        }
        let root = try EntryEditorTests.outline(unlock).id
        #expect(unlock.isEditable(root), "a unique group stays editable")
        fixture.session.newEntry(in: root)
        #expect(fixture.session.editor != nil)
    }

    @Test("A repeated entry UUID is shown (the first one) and never edited")
    func repeatedEntryIsReadOnly() async throws {
        let fixture = try await Self.fixture()
        #expect(fixture.session.entryDetail(fixture.twin)?.title == "Twin A")
        #expect(!fixture.session.canEditEntry(fixture.twin))
        #expect(fixture.session.entryEditor(fixture.twin) == nil)
        let unique = try EntryEditorTests.sampleLogin(fixture.session.unlock)
        #expect(fixture.session.canEditEntry(unique))
    }

    @Test("Group tags compare as stored: a repeat in another normal form is no change; a replacement is one")
    func groupTagsNormalised() async throws {
        let unlock = try await EntryEditorTests.opened()
        let id = try EntryEditorTests.outline(unlock).id
        let first = GroupEditorModel(group: try #require(unlock.group(id)), unlock: unlock)
        first.tagsText = "Caf\u{E9}"
        #expect(first.save())
        let second = GroupEditorModel(group: try #require(unlock.group(id)), unlock: unlock)
        second.tagsText = "Caf\u{E9}, Cafe\u{301}"
        #expect(!second.hasChanges, "the group would store the same tag")
        second.tagsText = "Cafe\u{301}"
        #expect(second.hasChanges, "another normal form replaces the tag")
    }

    @Test("A stored expiry outside the years 1 to 9999 is not given to the picker, and is said")
    func unreadableExpiry() async throws {
        let unlock = try await EntryEditorTests.opened()
        let editor = try EntryEditorTests.editor(unlock)
        editor.draft.expires = true
        editor.draft.expiryTime = KDBXTimestamp(secondsSinceYearOne: .min)
        #expect(editor.expiryPickerDate == nil)
        #expect(editor.hasUnreadableExpiry)
        let ordinary = KDBXTimestamp(Date(timeIntervalSinceReferenceDate: 900_000_000))
        editor.draft.expiryTime = ordinary
        #expect(editor.expiryPickerDate == ordinary.date)
        #expect(!editor.hasUnreadableExpiry)
    }
}
