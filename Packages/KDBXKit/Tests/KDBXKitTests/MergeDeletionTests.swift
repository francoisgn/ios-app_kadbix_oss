// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit
import Testing

/// LOT-016: what one side deleted and the other has, changed or not.
@Suite("Merge: deletions")
struct MergeDeletionTests {
    typealias Fixture = MergeFixture

    @Test("Untouched here and deleted there: deleted, and logged", arguments: [MergeSide.mine, .theirs])
    func deletedUntouched(side: MergeSide) throws {
        let erase: MergeRun.Edit = { try $0.erase(entry: 11, at: 7) }
        let run = try side == .mine ? MergeRun(mine: erase) : MergeRun(theirs: erase)
        #expect(run.plan.conflicts.isEmpty)
        #expect(run.plan.changes == [MergeChange(subject: .entry(Fixture.id(11)), kind: .deleted, from: side)])
        let merged = try run.database()
        #expect(Fixture.title(merged, 11) == nil)
        #expect(Fixture.deleted(merged) == [Fixture.id(11): Fixture.at(7)])
    }

    @Test("Edited here and deleted there: a conflict whatever the times, kept unless the user says otherwise", arguments: [5, 7, 9])
    func editedAndDeleted(edited: Int) throws {
        let run = try MergeRun(mine: { try $0.retitle(11, "a", at: edited) }, theirs: { try $0.erase(entry: 11, at: 7) })
        #expect(run.kinds == [.deletedBy(.theirs)])
        #expect(run.plan.conflicts.first?.suggested == .mine)
        let kept = try run.database()
        #expect(Fixture.title(kept, 11) == "a")
        #expect(kept.deletedObjects.isEmpty)
        // KeePass deletes it again unless it is later than the deletion.
        #expect(MergeTime(kept.firstEntry(Fixture.id(11))?.times?.lastModification) > MergeTime(Fixture.at(7)))
        // Chosen: in the bin, as any deletion, not gone.
        let deleted = try run.database(.theirs)
        let bin = try #require(deleted.recycleBinGroup)
        #expect(deleted.parent(ofEntry: Fixture.id(11)) == bin)
        #expect(try run.merged(.theirs).summary.resolved.values.allSatisfy { $0 == .theirs })
        #expect(Fixture.title(deleted, 11) == "a")
    }

    @Test("A deletion the user chooses is for good when the bin is off")
    func chosenDeletionWithoutBin() throws {
        var start = Fixture.base()
        start.meta.recycleBinEnabled = false
        let run = try MergeRun(from: start, mine: { try $0.erase(entry: 11, at: 5) }, theirs: { try $0.retitle(11, "b", at: 7) })
        #expect(run.plan.conflicts.first?.suggested == .theirs)
        let merged = try run.database(.mine)
        #expect(Fixture.title(merged, 11) == nil)
        #expect(Fixture.deleted(merged) == [Fixture.id(11): Fixture.now])
        #expect(Fixture.title(try run.database(), 11) == "b")
    }

    @Test("A chosen deletion never dates the row earlier than it was")
    func chosenDeletionKeepsLaterDate() throws {
        var start = Fixture.base()
        start.meta.recycleBinEnabled = false
        let run = try MergeRun(from: start, mine: { try $0.retitle(11, "a", at: 5) }, theirs: { try $0.erase(entry: 11, at: 150) })
        let merged = try run.database(.theirs)
        #expect(Fixture.deleted(merged) == [Fixture.id(11): Fixture.at(150)])
        // An untouched copy dated before that deletion is then deleted without a question.
        var old = start
        try old.rewrite(11) { $0.times?.lastModification = Fixture.at(120) }
        #expect(try merged.mergePlan(with: old, base: old).conflicts.isEmpty)
    }

    @Test("Without the base, a deletion there is a question: this copy may have been edited")
    func deletedWithoutBase() throws {
        let run = try MergeRun(knowsBase: false, theirs: { try $0.erase(entry: 11, at: 7) })
        #expect(run.kinds == [.deletedBy(.theirs)])
        #expect(Fixture.title(try run.database(), 11) == "E")
    }

    @Test("Gone from one side without a trace in its deleted objects: kept")
    func missingWithoutTrace() throws {
        let run = try MergeRun(theirs: { $0.root.groups[0].entries.removeFirst() })
        #expect(run.plan.conflicts.isEmpty)
        #expect(Fixture.title(try run.database(), 11) == "E")
    }

    @Test("Deleted before the base, and there again in an older copy of the file: a question, never back in silence")
    func deletedBeforeBase() throws {
        let old = Fixture.base()
        var start = old
        try start.erase(entry: 11, at: 5)
        let plan = try start.mergePlan(with: old, base: start)
        #expect(plan.conflicts.map(\.kind) == [.deletedBy(.mine)])
        // Kept elsewhere by a merge, which dated it after the deletion: back without a question.
        var kept = old
        try kept.retitle(11, "kept", at: 9)
        let known = try start.mergePlan(with: kept, base: start)
        #expect(known.conflicts.isEmpty)
        #expect(Fixture.title(try known.merged(recycleBinName: "", now: Fixture.now).database, 11) == "kept")
    }

    @Test("Emptied from the bin before the base, and still in the bin of an older copy: a question too")
    func emptiedBeforeBase() throws {
        var old = Fixture.base()
        old.makeBin(30, at: 0)
        try old.moveEntry(11, to: 30, at: 2)
        var start = old
        start.emptyRecycleBin(now: Fixture.at(5))
        let plan = try start.mergePlan(with: old, base: start)
        #expect(plan.conflicts.map(\.kind) == [.deletedBy(.mine)])
    }

    @Test("The bin deleted there goes when nothing is put in it, and stays for a chosen deletion")
    func binDeletedThere() throws {
        var start = Fixture.base()
        start.makeBin(30, at: 0)
        let run = try MergeRun(from: start, mine: { try $0.rename(3, "S2", at: 5); try $0.retitle(13, "D2", at: 5) }, theirs: { database in
            try database.erase(group: 3, at: 7)
            database.root.groups.removeLast()
            database.deletedObjects.append(DeletedObject(uuid: Fixture.id(30), deletionTime: Fixture.at(7)))
        })
        let ids = Dictionary(uniqueKeysWithValues: run.plan.conflicts.map { ($0.subject, $0.id) })
        let group = try #require(ids[.group(Fixture.id(3))]), entry = try #require(ids[.entry(Fixture.id(13))])
        let held = try run.plan.merged(choices: [group: .theirs], recycleBinName: "Bin", now: Fixture.now).database
        #expect(held.group(Fixture.id(30)) == nil && Fixture.parent(held, 13) == 3)
        let used = try run.plan.merged(choices: [entry: .theirs], recycleBinName: "Bin", now: Fixture.now).database
        #expect(Fixture.parent(used, 13) == 30 && Fixture.deleted(used)[Fixture.id(30)] == nil)
    }

    @Test("A deletion chosen against an edit dated in the future is logged after that edit")
    func chosenDeletionAfterFutureEdit() throws {
        var start = Fixture.base()
        start.meta.recycleBinEnabled = false
        let run = try MergeRun(from: start, mine: { try $0.erase(entry: 11, at: 5) }, theirs: { try $0.retitle(11, "b", at: 500) })
        let rows = Fixture.deleted(try run.database(.mine))
        #expect(MergeTime(rows[Fixture.id(11)].flatMap { $0 }) > MergeTime(Fixture.at(500)))
    }

    @Test("Deleted on both sides: deleted, the latest time stays")
    func deletedOnBoth() throws {
        let run = try MergeRun(mine: { try $0.erase(entry: 11, at: 5) }, theirs: { try $0.erase(entry: 11, at: 7) })
        #expect(run.plan.conflicts.isEmpty && run.plan.changes.isEmpty)
        #expect(Fixture.deleted(try run.database()) == [Fixture.id(11): Fixture.at(7)])
    }

    @Test("Moved here and deleted there: a conflict, kept where it was moved")
    func movedAndDeleted() throws {
        let run = try MergeRun(mine: { try $0.moveEntry(11, to: 2, at: 5) }, theirs: { try $0.erase(entry: 11, at: 7) })
        #expect(run.kinds == [.deletedBy(.theirs)])
        #expect(Fixture.parent(try run.database(), 11) == 2)
    }

    @Test("Put in the bin here and deleted for good there: it stays in the bin, without a question")
    func binnedAndDeleted() throws {
        let run = try MergeRun(mine: { $0.makeBin(30, at: 1); try $0.moveEntry(11, to: 30, at: 5) },
                               theirs: { try $0.erase(entry: 11, at: 7) })
        #expect(run.plan.conflicts.isEmpty)
        #expect(Fixture.parent(try run.database(), 11) == 30)
    }
}
