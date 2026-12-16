// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit
import Testing

/// Review of #211 (CodeRabbit): a file may repeat a group's or an entry's UUID. The edit lookups (`TreeIndex`) index one
/// of them and skip the other group's subtree; a screen that reads must still find every entry the outline lists, and
/// an editor must know which UUIDs name more than one object of a kind, so it never edits the wrong one.
@Suite("Database read lookup and repeated UUIDs")
struct DatabaseReadLookupTests {
    static func entry(_ title: String, uuid: UUID = UUID()) -> Entry {
        Entry(uuid: uuid, fields: [EntryField(key: "Title", value: .plain(title))])
    }

    static func database(_ root: Group) throws -> Database {
        var database = try KDBXSaveTests.database()
        database.root = root
        return database
    }

    @Test("An entry below the second of two sibling groups with one UUID: found by firstEntry, not by entry")
    func belowRepeatedGroup() throws {
        let shared = UUID()
        let hidden = Self.entry("Hidden")
        var first = Group(uuid: shared, name: "G1")
        first.entries = [hidden]
        let second = Group(uuid: shared, name: "G2")
        var root = Group(uuid: UUID(), name: "Root")
        root.groups = [first, second]
        let database = try Self.database(root)
        #expect(database.firstEntry(hidden.uuid)?.uuid == hidden.uuid)
        #expect(database.repeatedUUIDs == [shared])
        #expect(database.entry(hidden.uuid) == nil, "the edit lookup skips one subtree: why the reads need their own")
    }

    @Test("Two entries with one UUID: the first in document order is read; the UUID is repeated")
    func repeatedEntry() throws {
        let shared = UUID()
        var child = Group(uuid: UUID(), name: "Child")
        child.entries = [Self.entry("Second", uuid: shared)]
        var root = Group(uuid: UUID(), name: "Root")
        root.entries = [Self.entry("First", uuid: shared), Self.entry("Other")]
        root.groups = [child]
        let database = try Self.database(root)
        #expect(database.firstEntry(shared)?.field("Title")?.value.text == "First")
        #expect(database.repeatedUUIDs == [shared])
        #expect(database.firstEntry(UUID()) == nil)
    }

    @Test("A group and an entry sharing a UUID are not repeated: each kind has one, and both stay editable")
    func groupAndEntry() throws {
        let shared = UUID()
        var root = Group(uuid: UUID(), name: "Root")
        root.entries = [Self.entry("Entry", uuid: shared)]
        root.groups = [Group(uuid: shared, name: "Group")]
        #expect(try Self.database(root).repeatedUUIDs.isEmpty)
    }

    @Test("Uneditable: the repeated UUIDs, and every group and entry below a group whose UUID repeats (either copy)")
    func uneditable() throws {
        let shared = UUID()
        let hidden = Self.entry("Hidden"), kept = Self.entry("Kept"), free = Self.entry("Free")
        var nested = Group(uuid: UUID(), name: "Nested")
        nested.entries = [hidden]
        var first = Group(uuid: shared, name: "G1")
        first.groups = [nested]
        var second = Group(uuid: shared, name: "G2")
        second.entries = [kept]
        let sibling = Group(uuid: UUID(), name: "Sibling")
        var root = Group(uuid: UUID(), name: "Root")
        root.entries = [free]
        root.groups = [first, second, sibling]
        let database = try Self.database(root)
        #expect(database.uneditableUUIDs == [shared, nested.uuid, hidden.uuid, kept.uuid])
        #expect(database.group(nested.uuid) == nil, "the edit lookup cannot reach it")
        #expect(try Self.database(Group(uuid: UUID(), name: "Root")).uneditableUUIDs.isEmpty)
    }
}
