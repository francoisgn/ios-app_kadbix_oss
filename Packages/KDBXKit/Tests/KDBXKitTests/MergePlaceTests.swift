// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit
import Testing

/// LOT-016: where things are after a merge: moves, order, the recycle bin, groups moved into each other.
@Suite("Merge: places")
struct MergePlaceTests {
    typealias Fixture = MergeFixture

    @Test("Moved on one side: moved, whatever was edited on the other", arguments: MergeSide.allCases)
    func movedOnOneSide(side: MergeSide) throws {
        let move: MergeRun.Edit = { try $0.moveEntry(11, to: 2, at: 5) }
        let edit: MergeRun.Edit = { try $0.retitle(11, "new", at: 3) }
        let run = try side == .mine ? MergeRun(mine: move, theirs: edit) : MergeRun(mine: edit, theirs: move)
        #expect(run.plan.conflicts.isEmpty)
        #expect(run.plan.changes.contains(MergeChange(subject: .entry(Fixture.id(11)), kind: .moved, from: side)))
        #expect(run.plan.changes.contains(MergeChange(subject: .entry(Fixture.id(11)), kind: .edited, from: side.other)))
        let merged = try run.database()
        #expect(Fixture.parent(merged, 11) == 2 && Fixture.title(merged, 11) == "new")
        #expect(merged.firstEntry(Fixture.id(11))?.times?.locationChanged == Fixture.at(5))
    }

    @Test("Moved on both sides: a conflict, the latest move is suggested", arguments: [(5, 3, 2), (3, 5, 3), (5, 5, 2)])
    func movedOnBoth(mine: Int, theirs: Int, expected: Int) throws {
        let run = try MergeRun(mine: { try $0.moveEntry(11, to: 2, at: mine) }, theirs: { try $0.moveEntry(11, to: 3, at: theirs) })
        #expect(run.kinds == [.moved])
        #expect(run.plan.parent(of: .entry(Fixture.id(11)), on: .theirs)?.name == "S")
        #expect(Fixture.parent(try run.database(), 11) == expected)
        #expect(Fixture.parent(try run.database(.mine), 11) == 2)
        let chosen = try run.database(.theirs)
        #expect(Fixture.parent(chosen, 11) == 3)
        #expect(MergeTime(chosen.firstEntry(Fixture.id(11))?.times?.locationChanged) >= MergeTime(Fixture.at(max(mine, theirs))))
    }

    @Test("Moved to the same place on both sides is no conflict")
    func movedAlike() throws {
        let run = try MergeRun(mine: { try $0.moveEntry(11, to: 2, at: 5) }, theirs: { try $0.moveEntry(11, to: 2, at: 3) })
        #expect(run.plan.conflicts.isEmpty && run.plan.changes.isEmpty)
    }

    @Test("Two groups moved into each other: the latest move holds, the other is undone and reported", arguments: [(5, 3), (3, 5), (5, 5)])
    func cycle(mine: Int, theirs: Int) throws {
        let run = try MergeRun(mine: { try $0.moveGroup(1, to: 2, at: mine) }, theirs: { try $0.moveGroup(2, to: 1, at: theirs) })
        #expect(run.kinds == [.nested])
        let merged = try run.database()
        #expect(merged.allNumbers == run.mine.allNumbers)
        let first = Fixture.parent(merged, 1), second = Fixture.parent(merged, 2)
        #expect(mine > theirs ? first == 2 && second == 0 : theirs > mine ? first == 0 && second == 1 : first == 0 || second == 0)
        // The user takes the other move instead.
        let conflict = try #require(run.plan.conflicts.first)
        let other = try run.database(conflict.suggested.other)
        #expect(other.allNumbers == run.mine.allNumbers)
        #expect(Fixture.parent(other, 1) == second.map { $0 == 0 ? 0 : 2 } && Fixture.parent(other, 2) == first.map { $0 == 0 ? 0 : 1 })
    }

    @Test("Three groups moved in a ring over the two sides stay in the tree")
    func ringOfThree() throws {
        var start = Fixture.base()
        start.root.groups.append(Fixture.group(4, "K"))
        let run = try MergeRun(from: start, mine: { try $0.moveGroup(1, to: 2, at: 5); try $0.moveGroup(2, to: 4, at: 6) },
                               theirs: { try $0.moveGroup(4, to: 1, at: 7) })
        for side in [nil, .mine, .theirs] as [MergeSide?] {
            #expect(try run.database(side).allNumbers == start.allNumbers)
        }
    }

    @Test("Choices that put groups inside each other: the summary says which side each group's place is from")
    func contradictoryChoices() throws {
        var start = Fixture.base()
        start.root.groups += (40...43).map { Fixture.group($0, "") }
        let run = try MergeRun(from: start, mine: { try $0.moveGroup(40, to: 41, at: 5); try $0.moveGroup(41, to: 43, at: 5) },
                               theirs: { try $0.moveGroup(40, to: 42, at: 3); try $0.moveGroup(41, to: 40, at: 3) })
        let ids = Dictionary(uniqueKeysWithValues: run.plan.conflicts.map { ($0.subject, $0.id) })
        let first = try #require(ids[.group(Fixture.id(40))]), second = try #require(ids[.group(Fixture.id(41))])
        let result = try run.plan.merged(choices: [first: .mine, second: .theirs], recycleBinName: "", now: Fixture.now)
        #expect(result.database.allNumbers == start.allNumbers)
        // 40 where it was chosen; 41 could not go into it.
        #expect(result.summary.resolved == [first: .mine, second: .mine])
        let followed = try run.plan.merged(choices: [first: .theirs, second: .theirs], recycleBinName: "", now: Fixture.now)
        #expect(followed.summary.resolved == [first: .theirs, second: .theirs])
        for (number, id) in [(40, first), (41, second)] {
            let side = try #require(result.summary.resolved[id])
            #expect(Fixture.parent(result.database, number) == Fixture.parent(side == .mine ? run.mine : run.theirs, number))
        }
    }

    // MARK: Order

    @Test("New objects of both sides are all there, each side's in its order")
    func newOnBoth() throws {
        let run = try MergeRun(mine: { try $0.add(Fixture.entry(20, "a", at: 3), to: Fixture.id(1), now: Fixture.at(3)) },
                               theirs: { try $0.add(Fixture.entry(21, "b", at: 4), to: Fixture.id(1), now: Fixture.at(4)) })
        #expect(run.plan.conflicts.isEmpty)
        let numbers = try run.database().group(Fixture.id(1))?.entries.map { Int($0.uuid.uuid.15) } ?? []
        #expect(Set(numbers) == [11, 12, 20, 21] && Array(numbers.prefix(2)) == [11, 12])
    }

    @Test("Entries put in another order on one side only keep that order", arguments: MergeSide.allCases)
    func reordered(side: MergeSide) throws {
        let swap: MergeRun.Edit = { $0.root.groups[0].entries.reverse() }
        let add: MergeRun.Edit = { try $0.add(Fixture.entry(20, "a", at: 3), to: Fixture.id(1), now: Fixture.at(3)) }
        let run = try side == .mine ? MergeRun(mine: swap, theirs: add) : MergeRun(mine: add, theirs: swap)
        let numbers = try run.database().group(Fixture.id(1))?.entries.map { Int($0.uuid.uuid.15) } ?? []
        #expect(numbers.filter { $0 != 20 } == [12, 11] && numbers.count == 3)
    }

    // MARK: Recycle bin

    @Test("Edited here and put in the bin there: a conflict, kept out of the bin; chosen, it goes there with the edit")
    func editedAndRecycled() throws {
        var start = Fixture.base()
        start.makeBin(30, at: 0)
        let run = try MergeRun(from: start, mine: { try $0.retitle(11, "a", at: 3) }, theirs: { try $0.moveEntry(11, to: 30, at: 5) })
        #expect(run.kinds == [.recycledBy(.theirs)])
        #expect(run.plan.conflicts.first?.suggested == .mine)
        let kept = try run.database()
        #expect(Fixture.parent(kept, 11) == 1 && Fixture.title(kept, 11) == "a")
        let binned = try run.database(.theirs)
        #expect(Fixture.parent(binned, 11) == 30 && Fixture.title(binned, 11) == "a")
    }

    @Test("A group put in the bin there while an entry inside was edited or added here is a question too", arguments: [true, false])
    func groupRecycledWithEdits(added: Bool) throws {
        var start = Fixture.base()
        start.makeBin(30, at: 0)
        let run = try MergeRun(from: start, mine: { database in
            if added {
                try database.add(Fixture.entry(20, "N", at: 3), to: Fixture.id(3), now: Fixture.at(3))
            } else {
                try database.retitle(13, "D2", at: 3)
            }
        }, theirs: { try $0.moveGroup(1, to: 30, at: 5) })
        #expect(run.kinds == [.recycledBy(.theirs)])
        #expect(run.plan.conflicts.first?.subject == .group(Fixture.id(1)))
        #expect(Fixture.parent(try run.database(), 1) == 0)
        #expect(Fixture.parent(try run.database(.theirs), 1) == 30)
    }

    @Test("Put in the bin there and untouched here: in the bin")
    func recycled() throws {
        var start = Fixture.base()
        start.makeBin(30, at: 0)
        let run = try MergeRun(from: start, mine: { try $0.retitle(12, "x", at: 3) }, theirs: { try $0.moveEntry(11, to: 30, at: 5) })
        #expect(run.plan.conflicts.isEmpty)
        #expect(Fixture.parent(try run.database(), 11) == 30)
    }

    @Test("A bin made on each side: the latest is the bin and holds the other, so nothing deleted comes back", arguments: [
        (5, 3, 30, 31), (3, 5, 31, 30)
    ])
    func twoBins(mine: Int, theirs: Int, bin: Int, other: Int) throws {
        let run = try MergeRun(mine: { $0.makeBin(30, at: mine); try $0.moveEntry(11, to: 30, at: mine) },
                               theirs: { $0.makeBin(31, at: theirs); try $0.moveEntry(12, to: 31, at: theirs) })
        #expect(run.plan.conflicts.isEmpty)
        let merged = try run.database()
        #expect(merged.recycleBinGroup == Fixture.id(bin))
        #expect(Fixture.parent(merged, other) == bin)
        let folded = run.plan.changes.filter { $0.subject == .group(Fixture.id(other)) }.map(\.kind)
        #expect(Set(folded) == [.added, .moved])
        #expect(Fixture.parent(merged, 11) == 30 && Fixture.parent(merged, 12) == 31)
        #expect(merged.binnedEntryUUIDs == [Fixture.id(11), Fixture.id(12)])
    }
}

extension Database {
    /// The numbers of every group and entry in the tree, sorted (`MergeFixture.id`).
    var allNumbers: [Int] { liveUUIDs.map { Int($0.uuid.14) << 8 | Int($0.uuid.15) }.sorted() }
}
