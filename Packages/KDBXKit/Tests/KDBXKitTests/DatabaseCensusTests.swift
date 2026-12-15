// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import KDBXKit

/// The structural check of a save (ADR 0004 "decrypt and verify the new bytes", lesson K6): the census of what was read
/// back must be the census of the model that was saved. It sees a group, an entry, a history item, a field, an
/// attachment, a deleted object or a custom icon gone, a change of order, and a change of the tree's shape.
struct DatabaseCensusTests {
    static func database() throws -> Database {
        var database = try KDBXSaveTests.database()
        var entry = KDBXSaveTests.entry("with history", binaries: [EntryBinary(key: "a.txt", ref: 0)])
        entry.history = [KDBXSaveTests.entry("old one"), KDBXSaveTests.entry("old two")]
        database.root.groups = [Group(uuid: UUID(), name: "child", entries: [entry])]
        database.deletedObjects = [DeletedObject(uuid: UUID())]
        database.meta.customIcons = [CustomIcon(uuid: UUID(), data: [1])]
        return database
    }

    @Test("Equal for the same model; different when anything it counts is dropped or reordered")
    func detectsDrops() throws {
        let base = try Self.database()
        #expect(DatabaseCensus(base) == DatabaseCensus(base))
        let changes: [(String, (inout Database) -> Void)] = [
            ("group", { $0.root.groups = [] }),
            ("entry", { $0.root.entries.removeLast() }),
            ("entry order", { $0.root.entries.reverse() }),
            ("history item", { $0.root.groups[0].entries[0].history.removeLast() }),
            ("history of a history item", { $0.root.groups[0].entries[0].history[0].history = [KDBXSaveTests.entry("older")] }),
            ("field", { $0.root.entries[0].fields.removeLast() }),
            ("field key", { $0.root.entries[0].fields[0].key = "Other" }),
            ("attachment", { $0.root.groups[0].entries[0].binaries = [] }),
            ("deleted object", { $0.deletedObjects = [] }),
            ("custom icon", { $0.meta.customIcons = [] }),
            ("entry UUID", { $0.root.entries[0].uuid = UUID() }),
            ("group UUID", { $0.root.groups[0].uuid = UUID() })
        ]
        for (name, change) in changes {
            var changed = base
            change(&changed)
            #expect(DatabaseCensus(changed) != DatabaseCensus(base), "\(name)")
        }
    }

    @Test("The tree's shape: an entry moved to the next group in the walk, a nested group made a sibling")
    func treeShape() throws {
        // Walk order (`Database.forEachGroup`, last child first): root, B, C, A. Both changes keep that order and the
        // order of the entries: only the counts per group tell them apart.
        var database = try KDBXSaveTests.database()
        let groupA = Group(uuid: UUID(), name: "A")
        let groupC = Group(uuid: UUID(), name: "C")
        let groupB = Group(uuid: UUID(), name: "B", entries: [KDBXSaveTests.entry("moved")], groups: [groupC])
        database.root.groups = [groupA, groupB]
        var moved = database
        moved.root.groups[1].entries = []
        moved.root.groups[1].groups[0].entries = database.root.groups[1].entries
        var flattened = database
        flattened.root.groups = [groupA, groupC, Group(uuid: groupB.uuid, name: "B", entries: groupB.entries)]
        for (name, changed) in [("entry moved", moved), ("group made a sibling", flattened)] {
            #expect(DatabaseCensus(changed).groups.map(\.uuid) == DatabaseCensus(database).groups.map(\.uuid), "\(name)")
            #expect(DatabaseCensus(changed).items == DatabaseCensus(database).items, "\(name)")
            #expect(DatabaseCensus(changed) != DatabaseCensus(database), "\(name)")
        }
    }

    @Test("A history item that becomes an entry of the same UUID (same walk order) is a different census")
    func historyItemPromoted() throws {
        var database = try KDBXSaveTests.database()
        var entry = KDBXSaveTests.entry("current")
        var item = KDBXSaveTests.entry("previous")
        item.uuid = entry.uuid
        entry.history = [item]
        database.root.entries = [entry]
        var changed = database
        entry.history = []
        changed.root.entries = [item, entry]
        #expect(DatabaseCensus(changed).items.map(\.uuid) == DatabaseCensus(database).items.map(\.uuid))
        #expect(DatabaseCensus(changed) != DatabaseCensus(database))
    }

    @Test("A history item's own history made a sibling history item (same walk order): a different census")
    func nestedHistoryFlattened() throws {
        var database = try KDBXSaveTests.database()
        var entry = KDBXSaveTests.entry("current")
        var middle = KDBXSaveTests.entry("middle")
        let oldest = KDBXSaveTests.entry("oldest")
        middle.history = [oldest]
        entry.history = [middle]
        database.root.entries = [entry]
        var changed = database
        middle.history = []
        changed.root.entries[0].history = [oldest, middle]
        #expect(DatabaseCensus(changed).items.map(\.uuid) == DatabaseCensus(database).items.map(\.uuid))
        #expect(DatabaseCensus(changed) != DatabaseCensus(database))
    }

    @Test("A 4 092-level group tree is counted without recursion, on a 512 KiB stack")
    func deepTree() throws {
        var database = try KDBXSaveTests.database()
        var group = Group(uuid: UUID(), name: "deepest")
        for level in 0..<4_090 { group = Group(uuid: UUID(), name: "level \(level)", groups: [group]) }
        database.root.groups = [group]
        // Only the census runs on the small stack (a full save of such a tree is #191). The closure holds no
        // reference to the tree: freeing a deep tree recurses, so its last release must happen here, on this thread,
        // never on the small-stack thread when it drops its closure (a race that crashed the suite at random).
        let owner = TreeOwner(database)
        let unowned = Unmanaged.passUnretained(owner)
        let count = try withExtendedLifetime(owner) {
            try KDBXSaveTests.onSmallStack { DatabaseCensus(unowned.takeUnretainedValue().database).groups.count }
        }
        #expect(count == 4_092)
    }

    /// Keeps a database alive on the test's thread while another thread reads it without owning it.
    final class TreeOwner: @unchecked Sendable {
        let database: Database
        init(_ database: Database) { self.database = database }
    }
}
