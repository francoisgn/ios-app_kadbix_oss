// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit
import Testing

/// A file can repeat one object many times: every copy counts, and the cost grows with their number, not with its square. No
/// assertion on a duration (#157), nor a time limit, which cannot stop a test that never waits: these sizes take seconds, and
/// hours when each copy is merged with all those before it, more than a CI job has.
@Suite("Merge: many copies of one object")
struct MergeCopiesTests {
    typealias Fixture = MergeFixture
    typealias Unknown = MergeUnknownTests
    static let count = 20_000

    @Test("Deletion rows with one UUID, on both sides")
    func deletionRows() throws {
        func rows(_ tag: String) -> MergeRun.Edit {
            { database in
                database.deletedObjects = (0..<Self.count).map { index in
                    DeletedObject(uuid: Fixture.id(80), deletionTime: Fixture.at(index % 50),
                                  unknown: Unknown.unknown(["\(tag)\(index)"], ["\(tag)\(index)=1"]))
                }
            }
        }
        let merged = try MergeRun(mine: rows("m"), theirs: rows("t")).database()
        #expect(merged.deletedObjects.count == 1)
        let row = try #require(merged.deletedObjects.first)
        #expect(row.deletionTime == Fixture.at(49))
        #expect(row.unknown.elements.count == 2 * Self.count && row.unknown.attributes.count == 2 * Self.count)
    }

    @Test("Copies of one history version, and a history as wide below a history item", arguments: [false, true])
    func history(below: Bool) throws {
        func fill(_ tag: String) -> MergeRun.Edit {
            { database in
                let copies = (0..<Self.count).map { index in
                    var copy = Fixture.entry(11, "A")
                    copy.unknown = Unknown.unknown(["\(tag)\(index)"])
                    copy.fields[0].unknown = copy.unknown
                    copy.fields.append(EntryField(key: "Notes", value: .plain(""), unknown: copy.unknown))
                    return copy
                }
                try database.rewrite(11) { entry in
                    entry.history = copies
                    guard below else { return }
                    entry.history = [Fixture.entry(11, "parent")]
                    entry.history[0].history = copies
                }
            }
        }
        let run = try MergeRun(mine: fill("m"), theirs: fill("t"))
        let history = try #require(try run.database().firstEntry(Fixture.id(11))).history
        let copies = below ? try #require(history.first).history : history
        #expect(copies.count == Self.count)
        // Each version once per place: below a history item, copies pair one to one.
        let expected = below ? 2 : 2 * Self.count
        let first = try #require(copies.first)
        #expect(first.unknown.elements.count == expected)
        #expect(first.fields.map(\.key) == ["Title", "Notes"])
        #expect(first.fields.allSatisfy { $0.unknown.elements.count == expected })
        #expect(copies.last?.unknown.elements.first?.fragment.name == "m\(Self.count - 1)")
    }
}
