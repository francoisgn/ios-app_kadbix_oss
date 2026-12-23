// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit
import Testing
@testable import Kadbix

/// #299: Delete and Empty Recycle Bin, from the session to the open vault and its file. The tree: `PlacesModelTests.Fixture`.
@MainActor
@Suite("Delete, empty the recycle bin", .timeLimit(.minutes(1)))
struct DeleteModelTests {
    typealias Places = PlacesModelTests

    static func unchanged(_ fixture: Places.Fixture) -> Bool { !fixture.unlock.hasUnsavedChanges }

    // MARK: To the bin

    @Test("Bin on: an entry goes to the bin at once, and that is said; not saved yet; Restore puts it back in its group")
    func entryToBin() async throws {
        let fixture = try await Places.fixture()
        fixture.places.startDelete(.object(.entry(fixture.inA)))
        #expect(fixture.places.question == nil, "nothing to ask: it can be restored")
        #expect(fixture.places.notice == .recycled(name: "In A", entries: 0, groups: 0))
        #expect(fixture.parent(.entry(fixture.inA)) == fixture.bin)
        #expect(fixture.unlock.hasUnsavedChanges)
        #expect(try EntryEditorTests.outline(fixture.unlock).recycleBin?.entries.map(\.title) == ["Known", "Lost", "In A"])
        fixture.places.noticeRead()
        fixture.places.restore(.entry(fixture.inA))
        #expect(fixture.places.notice == .restored(name: "In A", group: "A", fallback: nil))
        #expect(fixture.parent(.entry(fixture.inA)) == fixture.groupA)
    }

    @Test("Bin on: a group goes with what it holds, and how much that is is said")
    func groupToBin() async throws {
        let fixture = try await Places.fixture()
        fixture.places.startDelete(.object(.group(fixture.groupA)))
        #expect(fixture.places.notice == .recycled(name: "A", entries: 1, groups: 1))
        #expect(fixture.parent(.group(fixture.groupA)) == fixture.bin)
        #expect(fixture.parent(.entry(fixture.inA)) == fixture.groupA)
    }

    @Test("No bin in the vault: one is made, with a name in the user's language")
    func binIsMade() async throws {
        let fixture = try await Places.fixture { database in
            database.root.groups.removeLast()
            database.meta.recycleBinUUID = nil
        }
        fixture.places.startDelete(.object(.entry(fixture.top)))
        let bin = try #require(try EntryEditorTests.outline(fixture.unlock).recycleBin)
        #expect(bin.name == String(localized: "Recycle Bin"))
        #expect(bin.entries.map(\.title) == ["Top"])
    }

    // MARK: For good

    @Test("In the bin, or with the bin off: asked first, with how much goes; nothing changes until the answer", arguments: [false, true])
    func forGoodIsAsked(binIsOff: Bool) async throws {
        let fixture = try await Places.fixture(binIsOff: binIsOff)
        let target = DeletionTarget.object(.group(binIsOff ? fixture.groupA : fixture.old))
        fixture.places.startDelete(target)
        let question = try #require(fixture.places.question)
        #expect(question.name == (binIsOff ? "A" : "Old"))
        #expect(question.deletion == Deletion(outcome: .deleted, isInBin: !binIsOff, entries: 1, groups: binIsOff ? 1 : 0))
        #expect(fixture.places.notice == nil)
        #expect(Self.unchanged(fixture))
        // Cancel.
        fixture.places.question = nil
        #expect(Self.unchanged(fixture))
        // Delete for Good.
        var heard: [String] = []
        fixture.session.announce = { heard.append($0) }
        fixture.places.startDelete(target)
        fixture.places.deleteForGood(try #require(fixture.places.question))
        #expect(fixture.places.question == nil)
        #expect(fixture.places.notice == nil, "the user has just said yes to it")
        #expect(heard.count == 1 && heard.first?.contains(question.name) == true)
        #expect(fixture.unlock.database?.group(binIsOff ? fixture.groupA : fixture.old) == nil)
        #expect(fixture.unlock.database?.firstEntry(binIsOff ? fixture.inA : fixture.older) == nil)
        #expect(fixture.unlock.hasUnsavedChanges)
    }

    @Test("Empty Recycle Bin: asked, with how much goes; the bin stays, empty; empty already: said", arguments: [false, true])
    func emptyBin(binIsOff: Bool) async throws {
        let fixture = try await Places.fixture(binIsOff: binIsOff)
        fixture.places.startDelete(.binContents)
        let question = try #require(fixture.places.question)
        #expect(question.deletion == Deletion(outcome: .deleted, isInBin: true, entries: 3, groups: 1))
        #expect(Self.unchanged(fixture))
        fixture.places.deleteForGood(question)
        let bin = try #require(fixture.unlock.database?.group(fixture.bin))
        #expect(bin.entries.isEmpty && bin.groups.isEmpty)
        #expect(fixture.unlock.database?.entry(fixture.inA) != nil)
        fixture.places.startDelete(.binContents)
        #expect(fixture.places.question == nil)
        #expect(fixture.places.notice == .refused(.binEmpty))
    }

    @Test("What was asked about changed before the answer: asked again, with what is true now")
    func askedAgain() async throws {
        let fixture = try await Places.fixture()
        fixture.places.startDelete(.object(.group(fixture.old)))
        let question = try #require(fixture.places.question)
        try fixture.unlock.move(.entry(fixture.lost), to: fixture.groupA)
        var database = try #require(fixture.unlock.database)
        try database.moveEntry(fixture.lost, to: fixture.old, now: KDBXTimestamp(.now))
        fixture.unlock.commit(database)
        fixture.places.deleteForGood(question)
        await fixture.places.next?.value
        #expect(fixture.unlock.database?.group(fixture.old) != nil)
        #expect(fixture.places.question?.deletion.entries == 2)
    }

    @Test("The bin turned off, listed as any group: emptied, not moved nor deleted; what it holds has every button (#300, point 6)")
    func binTurnedOff() async throws {
        let fixture = try await Places.fixture(binIsOff: true)
        func actions(_ object: DatabaseObject) -> PlaceActions {
            PlaceActions(places: fixture.places, object: object, isRestorable: false, recycleBin: fixture.bin)
        }
        #expect(actions(.group(fixture.bin)).isBin && !actions(.group(fixture.bin)).canMove)
        for object in [DatabaseObject.group(fixture.old), .entry(fixture.known), .group(fixture.groupA)] {
            #expect(!actions(object).isBin && actions(object).canMove)
        }
    }

    // MARK: Refused

    @Test("The top group, the bin, a group that holds it, an item that is gone: said, and the vault is unchanged", arguments: [false, true])
    func refused(binIsOff: Bool) async throws {
        let fixture = try await Places.fixture(binIsOff: binIsOff) { database in
            let bin = database.root.groups.removeLast()
            database.root.groups[0].groups.append(bin)
        }
        for (object, refusal) in [(DatabaseObject.group(fixture.root), PlaceRefusal.topGroup), (.group(fixture.bin), .recycleBin),
                                  (.group(fixture.groupA), .holdsBin), (.group(UUID()), .gone), (.entry(UUID()), .gone)] {
            fixture.places.startDelete(.object(object))
            #expect(fixture.places.question == nil)
            #expect(fixture.places.notice == .refused(refusal))
        }
        #expect(Self.unchanged(fixture))
    }

    @Test("A repeated identifier: the item is not deleted, nor for good what holds it, nor anything into a bin that shares its own")
    func repeatedIdentifiers() async throws {
        let twin = Places.entry("Twin")
        let fixture = try await Places.fixture { database in
            database.root.entries.append(twin)
            database.root.groups[1].groups[0].entries.append(twin)
        }
        for (target, refusal) in [(DeletionTarget.object(.entry(twin.uuid)), PlaceRefusal.sharedIdentifier),
                                  (.object(.group(fixture.old)), .holdsShared), (.binContents, .holdsShared)] {
            fixture.places.startDelete(target)
            #expect(fixture.places.question == nil)
            #expect(fixture.places.notice == .refused(refusal))
        }
        #expect(Self.unchanged(fixture))
        let shared = try await Places.fixture { database in
            var again = Group(name: "Bin twin")
            again.uuid = database.root.groups[1].uuid
            database.root.groups.append(again)
        }
        shared.places.startDelete(.object(.entry(shared.top)))
        #expect(shared.places.notice == .refused(.binShared))
        #expect(Self.unchanged(shared))
    }
}

extension DeleteModelTests {
    // MARK: Saving and locking

    @Test("During a save nothing is deleted, and that is said, also when the question was up before it started")
    func whileSaving() async throws {
        let fixture = try await Places.fixture()
        fixture.places.startDelete(.object(.entry(fixture.known)))
        let question = try #require(fixture.places.question)
        fixture.unlock.isSaving = true
        defer { fixture.unlock.isSaving = false }
        fixture.places.startDelete(.object(.entry(fixture.inA)))
        #expect(fixture.places.notice == .refused(.saving))
        fixture.places.noticeRead()
        fixture.places.deleteForGood(question)
        await fixture.places.next?.value
        #expect(fixture.places.notice == .refused(.saving), "once the question has left the screen")
        #expect(fixture.unlock.database?.entry(fixture.known) != nil)
        #expect(Self.unchanged(fixture))
    }

    @Test("A lock takes the question and the message away; a late answer deletes nothing and says nothing, open again or not",
          arguments: [false, true])
    func locked(opensAgain: Bool) async throws {
        let fixture = try await Places.fixture()
        fixture.places.startDelete(.object(.entry(fixture.known)))
        let question = try #require(fixture.places.question)
        fixture.session.deviceLocked()
        #expect(fixture.places.question == nil)
        if opensAgain { await VaultSessionTests.unlockAndWait(fixture.session) }
        fixture.places.deleteForGood(question)
        await fixture.places.next?.value
        #expect(fixture.places.notice == nil && fixture.places.question == nil)
        #expect(!fixture.unlock.hasUnsavedChanges)
        fixture.places.startDelete(.object(.entry(fixture.inA)))
        #expect((fixture.places.notice == nil) == !opensAgain)
        fixture.session.deviceLocked()
        #expect(fixture.places.notice == nil)
    }

    @Test("A refusal that waits for the question to go is dropped by a lock")
    func lockedWhileWaiting() async throws {
        let fixture = try await Places.fixture()
        fixture.places.startDelete(.object(.entry(fixture.known)))
        let question = try #require(fixture.places.question)
        fixture.unlock.isSaving = true
        fixture.places.deleteForGood(question)
        let next = fixture.places.next
        fixture.session.deviceLocked()
        await next?.value
        #expect(fixture.places.notice == nil)
    }

    /// A vault in a file, with the entries "Kept" and "Deleted" added, saved.
    struct Vault {
        let flow: SaveFlowTests.Flow
        let kept: UUID, deleted: UUID
    }

    static func vault() async throws -> Vault {
        let flow = try await SaveFlowTests.Flow()
        var database = try #require(flow.unlock.database)
        let kept = Places.entry("Kept"), deleted = Places.entry("Deleted")
        for entry in [kept, deleted] { try database.add(entry, to: database.root.uuid, now: KDBXTimestamp(.now)) }
        database.meta.recycleBinEnabled = true
        flow.unlock.commit(database)
        guard case .saved = await flow.session.save() else { throw CancellationError() }
        return Vault(flow: flow, kept: kept.uuid, deleted: deleted.uuid)
    }

    enum Way: CaseIterable { case save, deviceLock, leaving }

    @Test("A delete reaches the file with Save, with the save of a device lock and with the one of leaving: read back from it",
          arguments: Way.allCases)
    func reachesTheFile(way: Way) async throws {
        let vault = try await Self.vault()
        let (flow, deleted) = (vault.flow, vault.deleted)
        func write() async throws -> Database {
            switch way {
            case .save: _ = await flow.session.save()
            case .deviceLock:
                flow.session.deviceLocked()
                _ = await flow.session.lockSave?.value
                try await flow.reopen()
            case .leaving:
                flow.session.scenePhaseChanged(.background)
                _ = await flow.session.leavingSave?.value
                flow.session.scenePhaseChanged(.active)
            }
            return try #require(try await VaultOpenTests.opened(flow.url).database)
        }
        flow.session.places.startDelete(.object(.entry(deleted)))
        let recycled = try await write()
        #expect(recycled.canRestore(.entry(deleted)))
        #expect(recycled.deletedObjects.allSatisfy { $0.uuid != deleted })
        flow.session.places.noticeRead()
        flow.session.places.startDelete(.object(.entry(deleted)))
        #expect(try await VaultOpenTests.opened(flow.url).database?.entry(deleted) != nil, "asked, not done")
        flow.session.places.deleteForGood(try #require(flow.session.places.question))
        let final = try await write()
        #expect(final.firstEntry(deleted) == nil)
        #expect(final.deletedObjects.contains { $0.uuid == deleted })
        #expect(final.entry(vault.kept) != nil)
        #expect(!flow.unlock.hasUnsavedChanges)
    }

    // MARK: On screen

    @Test("Deleted from its own screen, to the bin or for good: back to the list; asked or refused: the screen stays")
    func leavesTheScreen() async throws {
        let fixture = try await Places.fixture()
        fixture.session.path = [.vault, .entry(fixture.inA)]
        fixture.places.startDelete(.object(.entry(fixture.inA)))
        #expect(fixture.session.path == [.vault])
        #expect(fixture.places.notice == .recycled(name: "In A", entries: 0, groups: 0), "said over the list")
        fixture.session.path = [.vault, .entry(fixture.inA)]
        fixture.places.startDelete(.object(.entry(fixture.inA)))
        #expect(fixture.session.path == [.vault, .entry(fixture.inA)])
        fixture.places.deleteForGood(try #require(fixture.places.question))
        #expect(fixture.session.path == [.vault])
        #expect(fixture.session.isOpened)
        fixture.session.path = [.vault, .entry(fixture.top)]
        fixture.places.startDelete(.object(.entry(fixture.known)))
        fixture.places.deleteForGood(try #require(fixture.places.question))
        #expect(fixture.session.path == [.vault, .entry(fixture.top)], "another entry's screen stays")
        // The group of the entry on screen goes for good, with the entry.
        fixture.session.path = [.vault, .entry(fixture.older)]
        fixture.places.startDelete(.object(.group(fixture.old)))
        fixture.places.deleteForGood(try #require(fixture.places.question))
        #expect(fixture.session.path == [.vault])
    }

    @Test("An editor or a picker on an item that is deleted meanwhile: refused with the reason, and the item does not come back")
    func underEditorAndPicker() async throws {
        let fixture = try await Places.fixture()
        let editor = try #require(fixture.session.entryEditor(fixture.known))
        editor.draft.title.text = "Edited"
        fixture.session.editGroup(fixture.old)
        guard case .group(let groupEditor) = fixture.session.editor else { Issue.record("no editor"); return }
        groupEditor.name = "Edited"
        fixture.places.startMove(.entry(fixture.known))
        let picker = try #require(fixture.places.picker)
        fixture.places.startDelete(.binContents)
        fixture.places.deleteForGood(try #require(fixture.places.question))
        #expect(!editor.save())
        #expect(editor.notice == .gone)
        #expect(!groupEditor.save())
        #expect(groupEditor.notice == .gone)
        #expect(!picker.choose(try Places.row(fixture.groupB, picker)))
        #expect(picker.refusal == .gone)
        #expect(fixture.unlock.database?.firstEntry(fixture.known) == nil)
    }
}
