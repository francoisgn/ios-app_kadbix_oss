// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit
import Testing
@testable import Kadbix

/// #213: Restore, Move and Edit Top Group, from the session to the open vault.
@MainActor
@Suite("Restore, move, edit the top group", .timeLimit(.minutes(1)))
struct PlacesModelTests {
    /// Root ─┬─ A (entry "In A") ─── B
    ///       ├─ entry "Top"
    ///       └─ Bin ─┬─ Old (entry "Older")
    ///               ├─ entry "Known", deleted from B
    ///               └─ entry "Lost", deleted from a group that is gone
    struct Fixture {
        let session: VaultSession
        let sandbox: VaultsModelTests.Sandbox
        let root: UUID, groupA: UUID, groupB: UUID, bin: UUID, old: UUID
        let inA: UUID, top: UUID, older: UUID, known: UUID, lost: UUID
        @MainActor var unlock: UnlockModel { session.unlock }
        @MainActor var places: PlacesModel { session.places }
        @MainActor func parent(_ object: DatabaseObject) -> UUID? { unlock.database?.parent(of: object) }
    }

    static func entry(_ title: String, from previous: UUID? = nil) -> Entry {
        var entry = Entry(fields: [EntryField(key: "Title", value: .plain(title))])
        entry.previousParentGroup = previous
        return entry
    }

    static func fixture(binIsOff: Bool = false, change: (inout Database) -> Void = { _ in }) async throws -> Fixture {
        var database = try EntryDetailTests.database()
        var groupA = Group(name: "A"), old = Group(name: "Old"), bin = Group(name: "Bin")
        let groupB = Group(name: "B")
        let inA = Self.entry("In A"), top = Self.entry("Top"), older = Self.entry("Older")
        let known = Self.entry("Known", from: groupB.uuid), lost = Self.entry("Lost", from: UUID())
        groupA.groups = [groupB]
        groupA.entries = [inA]
        old.entries = [older]
        bin.groups = [old]
        bin.entries = [known, lost]
        database.root.name = "Root"
        database.root.groups = [groupA, bin]
        database.root.entries = [top]
        database.meta.recycleBinUUID = bin.uuid
        database.meta.recycleBinEnabled = binIsOff ? false : nil
        change(&database)
        let opened = database
        let sandbox = try VaultsModelTests.Sandbox()
        let unlock = UnlockModel { _, _ in .success(.inMemory(opened)) }
        let session = VaultSession(vaults: VaultsModelTests.patient(sandbox.store), unlock: unlock)
        session.picked(try sandbox.file("A.kdbx"))
        await VaultSessionTests.unlockAndWait(session)
        return Fixture(
            session: session, sandbox: sandbox, root: database.root.uuid, groupA: groupA.uuid, groupB: groupB.uuid,
            bin: bin.uuid, old: old.uuid, inA: inA.uuid, top: top.uuid, older: older.uuid, known: known.uuid, lost: lost.uuid)
    }

    /// The row of a group in the picker.
    static func row(_ group: UUID, _ picker: GroupPickerModel?) throws -> MoveDestination {
        try #require(picker?.destinations.first { $0.group == group })
    }

    // MARK: Restore

    @Test("Restored to the group it was deleted from: said with both names, listed there, not saved yet")
    func restoreToOriginal() async throws {
        let fixture = try await Self.fixture()
        fixture.places.restore(.entry(fixture.known))
        #expect(fixture.places.notice == .restored(name: "Known", group: "B", fallback: nil))
        #expect(fixture.parent(.entry(fixture.known)) == fixture.groupB)
        #expect(fixture.unlock.hasUnsavedChanges)
        let outline = try EntryEditorTests.outline(fixture.unlock)
        #expect(outline.groups[0].groups[0].entries.map(\.title) == ["Known"])
        #expect(outline.recycleBin?.entries.map(\.title) == ["Lost"])
    }

    @Test("Its group is gone, or was never recorded: the top group, and that is said; bin on or off", arguments: [false, true])
    func restoreToTop(binIsOff: Bool) async throws {
        let fixture = try await Self.fixture(binIsOff: binIsOff)
        for (object, name) in [(DatabaseObject.entry(fixture.lost), "Lost"), (.entry(fixture.older), "Older"),
                               (.group(fixture.old), "Old")] {
            fixture.places.restore(object)
            #expect(fixture.places.notice == .restored(name: name, group: "Root", fallback: .missing))
            #expect(fixture.parent(object) == fixture.root)
        }
    }

    @Test("Its group's identifier repeats: the top group, as Move refuses that group, and the item can still move (review of #298)")
    func restoreBesideRepeated() async throws {
        let fixture = try await Self.fixture { database in
            var twin = Group(name: "B twin")
            twin.uuid = database.root.groups[0].groups[0].uuid
            database.root.groups.append(twin)
        }
        fixture.places.restore(.entry(fixture.known))
        #expect(fixture.places.notice == .restored(name: "Known", group: "Root", fallback: .repeatedUUID))
        #expect(fixture.parent(.entry(fixture.known)) == fixture.root)
        #expect(fixture.session.canEditEntry(fixture.known))
        fixture.places.startMove(.entry(fixture.known))
        #expect(fixture.places.picker != nil)
    }

    @Test("What is not in the bin, or not there, is not restored, and that is said; nothing is marked as not saved")
    func restoreRefused() async throws {
        let fixture = try await Self.fixture()
        for (object, refusal) in [(DatabaseObject.entry(fixture.top), PlaceRefusal.notInBin), (.group(fixture.bin), .notInBin),
                                  (.entry(UUID()), .gone), (.group(UUID()), .gone)] {
            fixture.places.restore(object)
            #expect(fixture.places.notice == .refused(refusal))
        }
        #expect(!fixture.unlock.hasUnsavedChanges)
    }

    // MARK: Move

    @Test("Move: the picker lists every group but the bin; the choice moves the entry, and VoiceOver hears where to")
    func moveEntry() async throws {
        let fixture = try await Self.fixture()
        var heard: [String] = []
        fixture.session.announce = { heard.append($0) }
        fixture.places.startMove(.entry(fixture.inA))
        let picker = try #require(fixture.places.picker)
        #expect(picker.name == "In A")
        #expect(picker.destinations.map(\.name) == ["Root", "A", "B"])
        #expect(!fixture.unlock.hasUnsavedChanges, "opening the picker changes nothing")
        #expect(picker.choose(try Self.row(fixture.groupB, picker)))
        #expect(fixture.parent(.entry(fixture.inA)) == fixture.groupB)
        #expect(fixture.unlock.hasUnsavedChanges)
        #expect(heard.count == 1)
        #expect(heard.first?.contains("B") == true)
    }

    @Test("A group moves with what it holds; an item in the bin can go to a group of the user's choice")
    func moveGroup() async throws {
        let fixture = try await Self.fixture()
        fixture.places.startMove(.group(fixture.groupB))
        #expect(fixture.places.picker?.choose(try Self.row(fixture.root, fixture.places.picker)) == true)
        #expect(fixture.parent(.group(fixture.groupB)) == fixture.root)
        fixture.places.startMove(.group(fixture.old))
        #expect(fixture.places.picker?.choose(try Self.row(fixture.groupA, fixture.places.picker)) == true)
        #expect(fixture.parent(.group(fixture.old)) == fixture.groupA)
        #expect(fixture.parent(.entry(fixture.older)) == fixture.old)
    }

    @Test("The top group, the bin, and an item that is gone: no picker, and the reason")
    func moveRefusedAtOnce() async throws {
        let fixture = try await Self.fixture()
        for (object, refusal) in [(DatabaseObject.group(fixture.root), PlaceRefusal.topGroup), (.group(fixture.bin), .recycleBin),
                                  (.entry(UUID()), .gone), (.group(UUID()), .gone)] {
            fixture.places.startMove(object)
            #expect(fixture.places.picker == nil)
            #expect(fixture.places.notice == .refused(refusal))
        }
    }

    @Test("Into itself, into what it holds, where it is already: refused with the reason, the picker stays")
    func moveRefusedByPicker() async throws {
        let fixture = try await Self.fixture()
        fixture.places.startMove(.group(fixture.groupA))
        let picker = try #require(fixture.places.picker)
        for (group, refusal) in [(fixture.groupA, PlaceRefusal.intoItself), (fixture.groupB, .intoItself), (fixture.root, .alreadyThere)] {
            #expect(!picker.choose(try Self.row(group, picker)))
            #expect(picker.refusal == refusal)
        }
        // The same from the vault itself, whatever a screen offers.
        #expect(throws: PlaceRefusal.intoItself) { try fixture.unlock.move(.group(fixture.groupA), to: fixture.groupB) }
        #expect(throws: PlaceRefusal.alreadyThere) { try fixture.unlock.move(.group(fixture.groupA), to: fixture.root) }
        #expect(throws: PlaceRefusal.destinationInBin) { try fixture.unlock.move(.entry(fixture.top), to: fixture.old) }
        #expect(throws: PlaceRefusal.destinationInBin) { try fixture.unlock.move(.entry(fixture.top), to: fixture.bin) }
        #expect(throws: PlaceRefusal.destinationGone) { try fixture.unlock.move(.entry(fixture.top), to: UUID()) }
        #expect(throws: PlaceRefusal.destinationGone) { try fixture.unlock.move(.group(fixture.groupA), to: UUID()) }
        #expect(!fixture.unlock.hasUnsavedChanges)
    }

    @Test("A destination that went away while the picker was up: said, nothing moves")
    func staleDestination() async throws {
        let fixture = try await Self.fixture()
        fixture.places.startMove(.entry(fixture.top))
        let picker = try #require(fixture.places.picker)
        let row = try Self.row(fixture.groupB, picker)
        var database = try #require(fixture.unlock.database)
        database.root.groups[0].groups = []
        fixture.unlock.commit(database)
        #expect(!picker.choose(row))
        #expect(picker.refusal == .destinationGone)
        #expect(fixture.parent(.entry(fixture.top)) == fixture.root)
    }

    @Test("A repeated identifier: the item is not moved or restored, the group is not a destination")
    func repeatedIdentifiers() async throws {
        let twin = Self.entry("Twin")
        let fixture = try await Self.fixture { database in
            database.root.entries += [twin, twin]
            var again = Group(name: "A again")
            again.uuid = database.root.groups[0].uuid
            database.root.groups.append(again)
            database.root.groups[1].entries.append(twin)
        }
        fixture.places.startMove(.entry(twin.uuid))
        #expect(fixture.places.notice == .refused(.sharedIdentifier))
        #expect(fixture.places.picker == nil)
        fixture.places.noticeRead()
        fixture.places.restore(.entry(twin.uuid))
        #expect(fixture.places.notice == .refused(.sharedIdentifier))
        fixture.places.startMove(.entry(fixture.top))
        let picker = try #require(fixture.places.picker)
        #expect(!picker.choose(try Self.row(fixture.groupA, picker)))
        #expect(picker.refusal == .destinationShared)
        #expect(throws: PlaceRefusal.destinationShared) { try fixture.unlock.move(.entry(fixture.top), to: fixture.groupA) }
        #expect(!fixture.unlock.hasUnsavedChanges)
    }

}

extension PlacesModelTests {
    // MARK: Saving and locking

    @Test("While the vault is being saved nothing moves and nothing is restored, and that is said")
    func whileSaving() async throws {
        let fixture = try await Self.fixture()
        fixture.places.startMove(.entry(fixture.top))
        let picker = try #require(fixture.places.picker)
        #expect(!picker.isSaving)
        fixture.unlock.isSaving = true
        #expect(picker.isSaving)
        #expect(!picker.choose(try Self.row(fixture.groupB, picker)))
        #expect(picker.refusal == .saving)
        fixture.places.restore(.entry(fixture.known))
        #expect(fixture.places.notice == .refused(.saving))
        fixture.places.picker = nil
        fixture.places.startMove(.entry(fixture.top))
        #expect(fixture.places.picker == nil)
        #expect(!fixture.unlock.hasUnsavedChanges)
        fixture.unlock.isSaving = false
    }

    @Test("A lock closes the picker and drops what was said; nothing moves in a locked vault", arguments: [true, false])
    func locked(byItself: Bool) async throws {
        let fixture = try await Self.fixture()
        fixture.places.startMove(.entry(fixture.top))
        let picker = try #require(fixture.places.picker)
        let row = try Self.row(fixture.groupB, picker)
        fixture.places.say(.restored(name: "Known", group: "B", fallback: nil))
        if byItself { fixture.session.deviceLocked() } else { fixture.session.requestLock() }
        #expect(fixture.places.picker == nil)
        #expect(fixture.places.notice == nil)
        #expect(!fixture.unlock.draftLost, "a picker holds nothing the user typed")
        #expect(!picker.choose(row))
        #expect(picker.refusal == .gone)
        fixture.places.restore(.entry(fixture.known))
        #expect(fixture.places.notice == nil, "nothing is said over a locked vault (#300)")
    }

    @Test("A move and a restore reach the file with Save: read back from it, each item is in its new group")
    func saved() async throws {
        let flow = try await SaveFlowTests.Flow()
        let root = try #require(flow.unlock.database?.root.uuid)
        let target = Group(name: "Target"), moved = Self.entry("Moved"), deleted = Self.entry("Deleted")
        var database = try #require(flow.unlock.database)
        let now = KDBXTimestamp(.now)
        try database.add(target, to: root, now: now)
        try database.add(moved, to: root, now: now)
        try database.add(deleted, to: target.uuid, now: now)
        try database.deleteEntry(deleted.uuid, recycleBinName: "Bin", now: now)
        flow.unlock.commit(database)
        flow.session.places.startMove(.entry(moved.uuid))
        let picker = try #require(flow.session.places.picker)
        #expect(picker.choose(try Self.row(target.uuid, picker)))
        flow.session.places.restore(.entry(deleted.uuid))
        guard case .saved = await flow.session.save() else { Issue.record("not saved"); return }
        #expect(!flow.unlock.hasUnsavedChanges)
        let stored = try #require(try await VaultOpenTests.opened(flow.url).database)
        #expect(Set(stored.group(target.uuid)?.entries.map(\.uuid) ?? []) == [moved.uuid, deleted.uuid])
        #expect(stored.entry(moved.uuid)?.previousParentGroup == root)
    }

    // MARK: Names

    @Test("An item or a group without a name is called Untitled, never an empty quote")
    func untitled() async throws {
        let nameless = Self.entry("")
        let fixture = try await Self.fixture { database in
            database.root.name = ""
            database.root.groups[1].entries.append(nameless)
        }
        fixture.places.restore(.entry(nameless.uuid))
        let untitled = String(localized: "Untitled")
        #expect(fixture.places.notice == .restored(name: untitled, group: untitled, fallback: .missing))
    }

    // MARK: Top group

    @Test("Edit Top Group opens the group editor on the root and renames it; a subgroup's editor is not the top group's")
    func topGroup() async throws {
        let fixture = try await Self.fixture()
        fixture.session.editTopGroup()
        guard case .group(let editor) = fixture.session.editor else { Issue.record("no editor"); return }
        #expect(editor.isTopGroup)
        #expect(editor.name == "Root")
        editor.name = "Household"
        #expect(editor.save())
        #expect(try EntryEditorTests.outline(fixture.unlock).name == "Household")
        #expect(fixture.unlock.hasUnsavedChanges)
        fixture.session.editGroup(fixture.groupA)
        guard case .group(let other) = fixture.session.editor else { Issue.record("no editor"); return }
        #expect(!other.isTopGroup)
    }

    @Test("A top group whose identifier another group has: not edited, and that is said")
    func topGroupShared() async throws {
        let fixture = try await Self.fixture { database in
            var twin = Group(name: "Twin")
            twin.uuid = database.root.uuid
            database.root.groups.append(twin)
        }
        fixture.session.editTopGroup()
        #expect(fixture.session.editor == nil)
        #expect(fixture.places.notice == .refused(.sharedIdentifier))
    }

    // MARK: The editor's "In the Recycle Bin"

    @Test("A new entry refused by the bin keeps what was typed, and goes to the group picked next")
    func newEntryToAnotherGroup() async throws {
        let fixture = try await Self.fixture(binIsOff: true)
        let editor = EntryEditorModel(draft: try #require(fixture.unlock.newEntryDraft(in: fixture.old)), unlock: fixture.unlock)
        editor.draft.title.text = "Typed"
        #expect(!editor.save())
        #expect(editor.notice == .inRecycleBin)
        #expect(editor.notice?.closesEditor == false)
        #expect(!editor.leaveRecycleBin(), "the picker comes first")
        let picker = try #require(editor.groupPicker)
        #expect(picker.name == nil)
        #expect(picker.destinations.map(\.name) == ["Root", "A", "B"])
        #expect(picker.choose(try Self.row(fixture.groupB, picker)))
        #expect(editor.draft.title.text == "Typed")
        #expect(editor.save())
        let added = try #require(fixture.unlock.database?.group(fixture.groupB)?.entries.last)
        #expect(added.field("Title")?.value.text == "Typed")
    }

    @Test("An entry deleted while it was edited: restored, the edit applied, and where it went is said (review of #298)",
          arguments: [false, true])
    func restoreFromEditor(groupIsGone: Bool) async throws {
        let fixture = try await Self.fixture()
        let editor = try #require(fixture.session.entryEditor(fixture.inA))
        editor.draft.title.text = "Edited"
        var database = try #require(fixture.unlock.database)
        try database.deleteEntry(fixture.inA, recycleBinName: "Bin", now: KDBXTimestamp(.now))
        if groupIsGone { database.root.groups.removeAll { $0.uuid == fixture.groupA } }
        fixture.unlock.commit(database)
        #expect(!editor.save())
        #expect(editor.notice == .inRecycleBin)
        #expect(editor.leaveRecycleBin())
        #expect(fixture.parent(.entry(fixture.inA)) == (groupIsGone ? fixture.root : fixture.groupA))
        #expect(fixture.unlock.database?.entry(fixture.inA)?.field("Title")?.value.text == "Edited")
        #expect(fixture.places.notice
            == .restored(name: "In A", group: groupIsGone ? "Root" : "A", fallback: groupIsGone ? .missing : nil))
    }

    @Test("The entry changed too while it was in the bin: the editor says that first, then where the entry went")
    func restoreFromStaleEditor() async throws {
        let fixture = try await Self.fixture()
        let editor = try #require(fixture.session.entryEditor(fixture.inA))
        editor.draft.title.text = "Edited"
        var database = try #require(fixture.unlock.database)
        var other = try #require(database.entry(fixture.inA))
        other.fields[0].value = .plain("Elsewhere")
        try database.update(other, now: KDBXTimestamp(.now))
        try database.deleteEntry(fixture.inA, recycleBinName: "Bin", now: KDBXTimestamp(.now))
        fixture.unlock.commit(database)
        #expect(!editor.save())
        #expect(!editor.leaveRecycleBin())
        #expect(editor.notice == .changedElsewhere)
        #expect(fixture.places.notice == nil, "one alert at a time")
        editor.notice = nil
        #expect(fixture.places.notice == .restored(name: "Elsewhere", group: "A", fallback: nil))
    }
}
