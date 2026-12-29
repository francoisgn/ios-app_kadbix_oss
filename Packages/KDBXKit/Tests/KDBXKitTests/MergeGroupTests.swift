// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit
import Testing

/// LOT-016: groups renamed, moved and deleted, with what they hold.
@Suite("Merge: groups")
struct MergeGroupTests {
    typealias Fixture = MergeFixture

    @Test("A group deleted there goes with what it holds when nothing in it changed")
    func groupDeleted() throws {
        let run = try MergeRun(theirs: { try $0.erase(group: 3, at: 7) })
        #expect(run.plan.conflicts.isEmpty)
        let merged = try run.database()
        #expect(merged.group(Fixture.id(3)) == nil && Fixture.title(merged, 13) == nil)
        #expect(Set(merged.deletedObjects.map(\.uuid)) == [Fixture.id(3), Fixture.id(13)])
    }

    @Test("A group deleted there stays when an entry inside was edited here; only that entry is a question")
    func groupDeletedEntryEdited() throws {
        let run = try MergeRun(mine: { try $0.retitle(13, "D2", at: 5) }, theirs: { try $0.erase(group: 3, at: 7) })
        #expect(run.kinds == [.deletedBy(.theirs)])
        #expect(run.plan.conflicts.first?.subject == .entry(Fixture.id(13)))
        let kept = try run.database()
        #expect(Fixture.parent(kept, 13) == 3 && Fixture.parent(kept, 3) == 1)
        #expect(kept.deletedObjects.isEmpty)
        let deleted = try run.database(.theirs)
        #expect(deleted.group(Fixture.id(3)) == nil)
        #expect(deleted.parent(ofEntry: Fixture.id(13)) == deleted.recycleBinGroup)
    }

    @Test("A group deleted there stays for what was added or moved into it here; the rest of it goes")
    func groupDeletedWithNewContents() throws {
        let run = try MergeRun(mine: { database in
            try database.add(Fixture.entry(20, "N", at: 3), to: Fixture.id(3), now: Fixture.at(3))
            try database.moveEntry(12, to: 3, at: 3)
        }, theirs: { try $0.erase(group: 3, at: 7) })
        #expect(run.plan.conflicts.isEmpty)
        let merged = try run.database()
        #expect(Fixture.parent(merged, 20) == 3 && Fixture.parent(merged, 12) == 3 && Fixture.title(merged, 13) == nil)
    }

    @Test("A group renamed or moved here and deleted there: a conflict, kept with all it holds", arguments: [true, false])
    func groupChangedAndDeleted(renamed: Bool) throws {
        let run = try MergeRun(mine: { database in
            if renamed { try database.rename(3, "S2", at: 5) } else { try database.moveGroup(3, to: 2, at: 5) }
        }, theirs: { try $0.erase(group: 3, at: 7) })
        #expect(run.kinds == [.deletedBy(.theirs)])
        #expect(run.plan.conflicts.first?.subject == .group(Fixture.id(3)))
        let kept = try run.database()
        #expect(Fixture.parent(kept, 3) == (renamed ? 1 : 2) && Fixture.parent(kept, 13) == 3)
        let deleted = try run.database(.theirs)
        #expect(Fixture.title(deleted, 13) == nil)
        #expect(deleted.parent(ofGroup: Fixture.id(3)) == deleted.recycleBinGroup)
    }

    @Test("A group chosen for deletion stays for an entry that is kept: the summary says so, and no bin is made")
    func chosenGroupDeletionHeldBack() throws {
        let run = try MergeRun(mine: { try $0.rename(3, "S2", at: 5); try $0.retitle(13, "D2", at: 5) },
                               theirs: { try $0.erase(group: 3, at: 7) })
        let group = try #require(run.plan.conflicts.first { $0.subject == .group(Fixture.id(3)) })
        let result = try run.plan.merged(choices: [group.id: .theirs], recycleBinName: "Bin", now: Fixture.now)
        #expect(result.database.group(Fixture.id(3))?.name == "S2" && Fixture.parent(result.database, 13) == 3)
        #expect(result.summary.resolved[group.id] == .mine)
        #expect(result.database.recycleBinGroup == nil && result.database.root.groups.count == 2)
    }

    @Test("The same plan and choices give the same vault, a new bin included")
    func newBinIsStable() throws {
        let run = try MergeRun(mine: { try $0.retitle(11, "a", at: 5) }, theirs: { try $0.erase(entry: 11, at: 7) })
        let bins = try [run.database(.theirs), run.database(.theirs)].map(\.recycleBinGroup)
        #expect(bins[0] != nil && bins[0] == bins[1])
    }

    @Test("A group renamed on both sides: a conflict, the latest is suggested")
    func groupRenamedOnBoth() throws {
        let run = try MergeRun(mine: { try $0.rename(1, "Ga", at: 5) }, theirs: { try $0.rename(1, "Gb", at: 3) })
        #expect(run.kinds == [.edited])
        #expect(try run.database().group(Fixture.id(1))?.name == "Ga")
        #expect(try run.database(.theirs).group(Fixture.id(1))?.name == "Gb")
        #expect(run.plan.group(.group(Fixture.id(1)), on: .theirs)?.name == "Gb")
    }

    @Test("A group renamed on one side takes that name without a question", arguments: MergeSide.allCases)
    func groupRenamed(side: MergeSide) throws {
        let edit: MergeRun.Edit = { try $0.rename(1, "new", at: 5) }
        let run = try side == .mine ? MergeRun(mine: edit) : MergeRun(theirs: edit)
        #expect(run.plan.conflicts.isEmpty)
        #expect(try run.database().group(Fixture.id(1))?.name == "new")
    }

    @Test("An older copy of the file changes nothing it cannot have changed: its older group is a question")
    func olderCopy() throws {
        let old = Fixture.base()
        var start = old
        try start.rename(1, "G2", at: 5)
        try start.retitle(11, "E2", at: 5)
        let plan = try start.mergePlan(with: old, base: start)
        #expect(plan.conflicts.map(\.subject) == [.group(Fixture.id(1))])
        let merged = try plan.merged(recycleBinName: "", now: Fixture.now).database
        #expect(Fixture.text(merged) == Fixture.text(start))
    }
}
