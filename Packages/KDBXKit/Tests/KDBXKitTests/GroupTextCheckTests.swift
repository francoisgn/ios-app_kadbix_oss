// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit
import Testing

/// #212 (LOT-040 part 2): a group editor checks the name, notes and tags it writes with the writer's own rule
/// (XML 1.0 §2.2 `Char`, `DatabaseXMLWriter.canWrite`) before LOT-014 `update(_ group:now:)`, so an edit is never
/// accepted that every later save would refuse.
@Suite("Group text check")
struct GroupTextCheckTests {
    @Test("Name, notes and tags with a character XML cannot carry are named, in field order")
    func unwritableFields() {
        var group = Group(uuid: UUID(), name: "Fine")
        group.notes = "Line one\nline two\ttabbed"
        group.tags = "web;mail"
        #expect(group.unwritableFields.isEmpty)
        group.name = "Bad\u{0}name"
        #expect(group.unwritableFields == [.name])
        group.tags = "ok;bad\u{B}tag"
        #expect(group.unwritableFields == [.name, .tags])
        group.notes = "\u{FFFE}"
        #expect(group.unwritableFields == [.name, .notes, .tags])
    }

    @Test("The check agrees with the save: a group it passes saves, a group it names is refused")
    func agreesWithSave() throws {
        var database = try KDBXSaveTests.database()
        var group = database.root
        group.name = "Renamed\u{1}"
        #expect(group.unwritableFields == [.name])
        try database.update(group, now: KDBXTimestamp(secondsSinceYearOne: 63_000_000_000))
        #expect(throws: KDBXSaveError.self) { try KDBXDatabase.save(database, key: KDBXSaveTests.key(), options: .tests()) }
        group.name = "Renamed"
        #expect(group.unwritableFields.isEmpty)
        try database.update(group, now: KDBXTimestamp(secondsSinceYearOne: 63_000_000_000))
        _ = try KDBXDatabase.save(database, key: KDBXSaveTests.key(), options: .tests())
    }
}
