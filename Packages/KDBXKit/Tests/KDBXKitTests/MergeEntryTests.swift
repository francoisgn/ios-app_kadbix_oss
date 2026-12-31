// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit
import Testing

/// LOT-016: entries edited on one side or both (docs/lots/LOT-016-merge-engine.md).
@Suite("Merge: entries")
struct MergeEntryTests {
    typealias Fixture = MergeFixture

    // MARK: Edits

    @Test("Edited on one side, that version is taken without a question", arguments: MergeSide.allCases)
    func editedOnOneSide(side: MergeSide) throws {
        let edit: MergeRun.Edit = { try $0.retitle(11, "new", at: 5) }
        let run = try side == .mine ? MergeRun(mine: edit) : MergeRun(theirs: edit)
        #expect(run.plan.conflicts.isEmpty)
        #expect(run.plan.changes == [MergeChange(subject: .entry(Fixture.id(11)), kind: .edited, from: side)])
        let result = try run.merged()
        #expect(Fixture.title(result.database, 11) == "new")
        #expect(Fixture.history(result.database, 11) == ["E"])
        #expect(result.summary.entries(.edited) == (side == .theirs ? 1 : 0))
        #expect(Fixture.text(result.database) == Fixture.text(side == .mine ? run.mine : run.theirs))
    }

    @Test("Edited on both sides: a conflict, the latest is suggested, the other version goes to the history", arguments: [
        (5, 3, MergeSide.mine), (3, 5, .theirs), (5, 5, .mine)
    ])
    func editedOnBoth(mine: Int, theirs: Int, suggested: MergeSide) throws {
        let run = try MergeRun(mine: { try $0.retitle(11, "a", at: mine) }, theirs: { try $0.retitle(11, "b", at: theirs) })
        #expect(run.kinds == [.edited])
        #expect(run.plan.conflicts.first?.suggested == suggested)
        #expect(run.plan.conflicts.first?.subject == .entry(Fixture.id(11)))
        for (choice, side) in [(nil, suggested), (.mine, .mine), (.theirs, .theirs)] as [(MergeSide?, MergeSide)] {
            let result = try run.merged(choice)
            #expect(Fixture.title(result.database, 11) == (side == .mine ? "a" : "b"))
            #expect(Fixture.history(result.database, 11) == ["E", side == .mine ? "b" : "a"])
            #expect(result.summary.resolved == [run.plan.conflicts[0].id: side])
            // Another app that only looks at the time takes the same version.
            let times = [result.database, run.mine, run.theirs].map { MergeTime($0.firstEntry(Fixture.id(11))?.times?.lastModification) }
            #expect(times[0] >= times[1] && times[0] >= times[2])
        }
    }

    @Test("The history tells which version comes from the other, without the base and with a clock that is behind")
    func ancestryBeforeTimes() throws {
        var start = Fixture.base()
        try start.retitle(11, "E2", at: 50)
        let run = try MergeRun(from: start, knowsBase: false, mine: { try $0.retitle(11, "E3", at: 5) })
        #expect(run.plan.conflicts.isEmpty)
        let entry = try #require(try run.database().firstEntry(Fixture.id(11)))
        #expect(Fixture.title(entry) == "E3")
        #expect(entry.history.map(Fixture.title) == ["E", "E2"])
        #expect(entry.times?.lastModification == Fixture.now)
    }

    @Test("An entry put back to an earlier content is an edit like another")
    func revertedContent() throws {
        var start = Fixture.base()
        try start.retitle(11, "E2", at: 3)
        let run = try MergeRun(from: start, knowsBase: false, theirs: { try $0.retitle(11, "E", at: 7) })
        #expect(run.plan.conflicts.isEmpty)
        #expect(Fixture.title(try run.database(), 11) == "E")
    }

    @Test("What another app only spells differently is no edit: absent defaults, empty standard fields, line endings, flags")
    func otherSpelling() throws {
        let run = try MergeRun(mine: { database in
            try database.rewrite(11) { entry in
                entry.fields.append(EntryField(key: "Notes", value: .plain("a\r\nb")))
                entry.times?.lastModification = Fixture.at(4)
            }
        }, theirs: { database in
            try database.rewrite(11) { entry in
                entry.fields += [EntryField(key: "Notes", value: .secret("a\nb")), EntryField(key: "UserName", value: .plain(""))]
                entry.iconID = 0
                entry.qualityCheck = true
                entry.autoType = AutoType(enabled: true, dataTransferObfuscation: 0)
                entry.times?.expires = false
                entry.times?.expiry = Fixture.at(4)
                entry.times?.lastModification = Fixture.at(4)
                entry.times?.lastAccess = Fixture.at(9)
                entry.times?.usageCount = 7
            }
        })
        #expect(run.plan.conflicts.isEmpty && run.plan.changes.isEmpty)
        let entry = try #require(try run.database().firstEntry(Fixture.id(11)))
        #expect(entry.history.isEmpty)
        #expect(entry.field("Notes")?.value.text == "a\r\nb")
        #expect(entry.times?.lastAccess == Fixture.at(9) && entry.times?.usageCount == 7)
    }

    @Test("An entry given another custom icon is edited")
    func iconChanged() throws {
        var start = Fixture.base()
        start.meta.customIcons = [40, 41].map { CustomIcon(uuid: Fixture.id($0), data: [UInt8($0)]) }
        try start.rewrite(11) { $0.customIconUUID = Fixture.id(40) }
        let run = try MergeRun(from: start, theirs: { database in
            try database.rewrite(11) { $0.customIconUUID = Fixture.id(41); $0.times?.lastModification = Fixture.at(5) }
        })
        #expect(run.plan.changes.contains(MergeChange(subject: .entry(Fixture.id(11)), kind: .edited, from: .theirs)))
        #expect(try run.database().firstEntry(Fixture.id(11))?.customIconUUID == Fixture.id(41))
    }
}

extension Database {
    /// Changes an entry in place, without history or times.
    mutating func rewrite(_ number: Int, _ body: (inout Entry) -> Void) throws {
        let location = try #require(TreeIndex(root).entryLocation(MergeFixture.id(number)))
        Self.modify(&root, path: location.group[...]) { body(&$0.entries[location.index]) }
    }
}
