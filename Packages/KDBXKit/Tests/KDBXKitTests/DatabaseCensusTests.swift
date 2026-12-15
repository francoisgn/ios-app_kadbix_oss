// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import KDBXKit

/// The structural check of a save (ADR 0004 "decrypt and verify the new bytes", lesson K6): the census of what was read
/// back must be the census of the model that was saved. It sees a group, an entry, a history item, a field, an
/// attachment, a deleted object or a custom icon gone, and a change of order.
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

    @Test("A 2 000-level group tree is counted without recursion")
    func deepTree() throws {
        var database = try KDBXSaveTests.database()
        var group = Group(uuid: UUID(), name: "deepest")
        for level in 0..<2_000 { group = Group(uuid: UUID(), name: "level \(level)", groups: [group]) }
        database.root.groups = [group]
        #expect(DatabaseCensus(database).groups.count == 2_002)
    }
}
