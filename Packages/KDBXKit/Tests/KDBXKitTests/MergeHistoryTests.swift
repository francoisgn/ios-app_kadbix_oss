// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit
import Testing

/// LOT-016: the history of an entry after a merge, and the version that is not kept.
@Suite("Merge: history")
struct MergeHistoryTests {
    typealias Fixture = MergeFixture

    @Test("Both histories are merged, sorted by time, without duplicates")
    func historyMerged() throws {
        let run = try MergeRun(mine: { try $0.retitle(11, "a1", at: 1); try $0.retitle(11, "a4", at: 4) },
                               theirs: { try $0.retitle(11, "b2", at: 2); try $0.retitle(11, "b3", at: 3) })
        #expect(Fixture.history(try run.database(), 11) == ["E", "a1", "b2", "b3"])
        #expect(Fixture.history(try run.database(.theirs), 11) == ["E", "a1", "b2", "a4"])
    }

    @Test("Two versions of the same second are both kept in the history")
    func historySameTime() throws {
        let run = try MergeRun(mine: { try $0.retitle(11, "a1", at: 1); try $0.retitle(11, "a4", at: 4) },
                               theirs: { try $0.retitle(11, "b1", at: 1); try $0.retitle(11, "b3", at: 3) })
        #expect(Set(Fixture.history(try run.database(), 11)) == ["E", "a1", "b1", "b3"])
    }

    @Test("The merged history is within the vault's limits, and the version that lost the conflict stays beside them", arguments: [
        (0, ["b1"]), (1, ["b1", "a3"]), (2, ["b1", "a2", "a3"]), (3, ["E", "b1", "a2", "a3"])
    ])
    func historyLimits(limit: Int, expected: [String]) throws {
        var start = Fixture.base()
        start.meta.historyMaxItems = 10
        let run = try MergeRun(from: start, mine: { database in
            for hour in 2...4 { try database.retitle(11, "a\(hour)", at: hour) }
            database.meta.historyMaxItems = Int32(limit)
        }, theirs: { try $0.retitle(11, "b1", at: 1); $0.meta.historyMaxItems = Int32(limit) })
        #expect(Fixture.history(try run.database(), 11) == expected)
    }

    @Test("Versions known to one side only are added when the entry itself is the same", arguments: MergeSide.allCases)
    func historyOnly(removedBy side: MergeSide) throws {
        var start = Fixture.base()
        try start.retitle(11, "E2", at: 1)
        let remove: MergeRun.Edit = { try $0.removeHistory(of: Fixture.id(11), at: [0]) }
        let run = try side == .mine ? MergeRun(from: start, mine: remove) : MergeRun(from: start, theirs: remove)
        #expect(run.plan.conflicts.isEmpty)
        #expect(run.plan.changes == [MergeChange(subject: .entry(Fixture.id(11)), kind: .history, from: side.other)])
        #expect(Fixture.history(try run.database(), 11) == ["E"])
    }

    @Test("A history over the limits that stays is a change for the file that does not have it")
    func historyKeptOverLimits() throws {
        var start = Fixture.base()
        start.meta.historyMaxItems = 0
        let run = try MergeRun(from: start, mine: { database in
            try database.rewrite(11) { $0.history = [Fixture.entry(11, "A")] }
        })
        #expect(Fixture.history(try run.database(), 11) == ["A"])
        #expect(run.plan.changes == [MergeChange(subject: .entry(Fixture.id(11)), kind: .history, from: .mine)])
    }

    @Test("The version that lost a conflict goes with the next edit of the entry when the limits have no room (G37)")
    func loserGoesWithTheNextEdit() throws {
        var start = Fixture.base()
        start.meta.historyMaxItems = 1
        let run = try MergeRun(from: start, mine: { try $0.retitle(11, "a", at: 1) }, theirs: { try $0.retitle(11, "b", at: 2) })
        var merged = try run.database()
        #expect(Fixture.title(merged, 11) == "b" && Fixture.history(merged, 11).contains("a"))
        try merged.retitle(11, "c", at: 300)
        #expect(Fixture.history(merged, 11) == ["b"])
    }

    @Test("The version that lost a conflict goes with the other device's next merge when the limits have no room (G37)")
    func loserGoesOnTheOtherDevice() throws {
        var start = Fixture.base()
        start.meta.historyMaxItems = 0
        let run = try MergeRun(from: start, mine: { try $0.retitle(11, "a", at: 1) }, theirs: { try $0.retitle(11, "b", at: 2) })
        let merged = try run.database()
        #expect(Fixture.title(merged, 11) == "b" && Fixture.history(merged, 11) == ["a"])
        let other = try run.theirs.mergePlan(with: merged, base: run.theirs).merged(recycleBinName: "", now: Fixture.now).database
        #expect(Fixture.title(other, 11) == "b" && Fixture.history(other, 11).isEmpty)
    }

    /// KeePass drops unknown elements and empties a value of white space only, in the history too (KDBX-NOTES G4, G33).
    @Test("What another app dropped while saving stays in the history, also when it edited the entry", arguments: [true, false])
    func poorerCopies(edited: Bool) throws {
        var start = Fixture.base()
        try start.rewrite(11) { entry in
            entry.fields.append(EntryField(key: "Spaces", value: .plain("  ")))
            entry.fields[0].unknown.attributes = [UnknownXMLAttribute(element: "Value", name: "x", value: "y")]
        }
        try start.retitle(11, "E2", at: 1)
        try start.rewrite(11) { $0.fields.append(EntryField(key: "Spaces", value: .plain("   "))) }
        func clean(_ entry: inout Entry) {
            for index in entry.fields.indices {
                entry.fields[index].unknown = UnknownXML()
                if entry.fields[index].key == "Spaces" { entry.fields[index].value = .plain("") }
            }
        }
        let run = try MergeRun(from: start, theirs: { database in
            try database.rewrite(11) { entry in
                clean(&entry)
                for index in entry.history.indices { clean(&entry.history[index]) }
                if edited {
                    entry.history.append(entry)
                    entry.history[1].history = []
                    entry.fields[0].value = .plain("E3")
                }
                entry.times?.lastModification = Fixture.at(5)
            }
        })
        #expect(run.plan.conflicts.isEmpty)
        let entry = try #require(try run.database().firstEntry(Fixture.id(11)))
        #expect(Fixture.title(entry) == (edited ? "E3" : "E2"))
        #expect(entry.history.map(Fixture.title) == ["E", "E2"])
        #expect(entry.history.map { $0.field("Spaces")?.value.text } == ["  ", "   "])
        #expect(entry.history[0].fields[0].unknown.attributes.count == 1)
    }
}
