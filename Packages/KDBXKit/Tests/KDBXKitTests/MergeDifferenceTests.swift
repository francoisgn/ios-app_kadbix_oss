// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit
import Testing

/// #41: what differs between the two versions of an object, by name, for the merge screen.
@Suite("Merge: differences by name")
struct MergeDifferenceTests {
    typealias Fixture = MergeFixture

    private static func expire(_ times: inout Times?) {
        times?.expires = true
        times?.expiry = Fixture.at(500)
    }

    static let entryEdits: [(MergeDifference, @Sendable (inout Entry, inout Database) -> Void)] = [
        (.field("Title"), { entry, _ in entry.fields[0].value = .plain("Other") }),
        (.field("Password"), { entry, _ in entry.fields.append(EntryField(key: "Password", value: .secret("new"))) }),
        (.field("Code"), { entry, _ in entry.fields.append(EntryField(key: "Code", value: .plain(""))) }),
        (.attachments, { $0.binaries = [EntryBinary(key: "f", ref: $1.attachmentReference([1], protectInMemory: false))] }),
        (.icon, { entry, _ in entry.iconID = 7 }),
        (.expiry, { entry, _ in expire(&entry.times) }),
        (.tags, { entry, _ in entry.tags = "one;two" }),
        (.other, { entry, _ in entry.foregroundColor = "#FF0000" }),
        (.other, { entry, _ in entry.backgroundColor = "#FF0000" }),
        (.other, { entry, _ in entry.overrideURL = "cmd://x" }),
        (.other, { entry, _ in entry.qualityCheck = false }),
        (.other, { entry, _ in entry.customData = [CustomDataItem(key: "k", value: "v", lastModificationTime: nil)] }),
        (.other, { entry, _ in entry.autoType = AutoType(enabled: false) })
    ]

    @Test("Each part of an entry is named, alone, whichever side changed it", arguments: entryEdits.indices)
    func entries(index: Int) throws {
        let (expected, change) = Self.entryEdits[index]
        let edit = { (database: inout Database) in
            var entry = try #require(database.firstEntry(Fixture.id(11)))
            change(&entry, &database)
            try database.update(entry, now: Fixture.at(5))
        }
        #expect(try MergeRun(theirs: edit).plan.differences(.entry(Fixture.id(11))) == [expected])
        #expect(try MergeRun(mine: edit).plan.differences(.entry(Fixture.id(11))) == [expected])
        #expect(try MergeRun(mine: edit, theirs: edit).plan.differences(.entry(Fixture.id(11))).isEmpty)
    }

    static let groupEdits: [(MergeDifference, @Sendable (inout Group) -> Void)] = [
        (.name, { $0.name = "Other" }), (.notes, { $0.notes = "text" }), (.icon, { $0.iconID = 7 }),
        (.expiry, { expire(&$0.times) }), (.tags, { $0.tags = "one" }),
        (.other, { $0.enableSearching = .disabled }), (.other, { $0.defaultAutoTypeSequence = "{TAB}" })
    ]

    @Test("Each part of a group is named, alone", arguments: groupEdits.indices)
    func groups(index: Int) throws {
        let (expected, change) = Self.groupEdits[index]
        let run = try MergeRun(theirs: { database in
            var group = try #require(database.group(Fixture.id(1)))
            change(&group)
            try database.update(group, now: Fixture.at(5))
        })
        #expect(run.plan.differences(.group(Fixture.id(1))) == [expected])
        #expect(run.plan.differences(.group(Fixture.id(2))).isEmpty)
    }

    @Test("What another app only spells otherwise is no difference; one side without the object, or a setting: none to name")
    func nothingToName() throws {
        let run = try MergeRun(mine: { database in
            var entry = try #require(database.firstEntry(Fixture.id(11)))
            entry.fields += [EntryField(key: "Notes", value: .plain("a\r\nb"))]
            try database.update(entry, now: Fixture.at(5))
            try database.erase(entry: 12, at: 6)
        }, theirs: { database in
            var entry = try #require(database.firstEntry(Fixture.id(11)))
            entry.fields += [EntryField(key: "Notes", value: .plain("a\nb")), EntryField(key: "URL", value: .plain(" "))]
            try database.update(entry, now: Fixture.at(5))
            database.meta.databaseName = "Other"
        })
        #expect(run.plan.differences(.entry(Fixture.id(11))).isEmpty)
        #expect(run.plan.differences(.entry(Fixture.id(12))).isEmpty)
        #expect(run.plan.differences(.setting(.name)).isEmpty)
    }

    @Test("A field name spelt with another form of its accent is another field, as for the merge")
    func fieldNamesByTheirBytes() throws {
        func named(_ key: String) -> (inout Database) throws -> Void {
            { database in
                var entry = try #require(database.firstEntry(Fixture.id(11)))
                entry.fields.append(EntryField(key: key, value: .plain("v")))
                try database.update(entry, now: Fixture.at(5))
            }
        }
        let differences = try MergeRun(mine: named("\u{E9}"), theirs: named("e\u{301}")).plan.differences(.entry(Fixture.id(11)))
        #expect(differences.count == 2)
    }

    @Test("The date of each version: an object's, a setting's own, none when it has none")
    func lastChange() throws {
        let run = try MergeRun(mine: { database in
            try database.retitle(11, "Mine", at: 5)
            (database.meta.databaseName, database.meta.databaseNameChanged) = ("mine", Fixture.at(6))
        }, theirs: { database in
            try database.erase(entry: 12, at: 7)
            (database.meta.databaseName, database.meta.databaseNameChanged) = ("theirs", Fixture.at(8))
        })
        #expect(run.plan.lastChange(of: .entry(Fixture.id(11)), on: .mine) == Fixture.at(5))
        #expect(run.plan.lastChange(of: .entry(Fixture.id(12)), on: .theirs) == nil)
        #expect(run.plan.lastChange(of: .setting(.name), on: .mine) == Fixture.at(6))
        #expect(run.plan.lastChange(of: .setting(.name), on: .theirs) == Fixture.at(8))
        #expect(run.plan.lastChange(of: .setting(.encryption), on: .mine) == nil)
    }

    @Test("On random vaults: every edit or conflict of content has a name")
    func everyEditHasAName() throws {
        for seed in MergePropertyTests.seeds {
            let plan = try MergePropertyTests.run(seed).plan
            for conflict in plan.conflicts where conflict.kind == .edited {
                if case .object = conflict.subject { #expect(!plan.differences(conflict.subject).isEmpty, "seed \(seed)") }
            }
            for change in plan.changes where change.kind == .edited {
                if case .object = change.subject { #expect(!plan.differences(change.subject).isEmpty, "seed \(seed)") }
            }
        }
    }
}
