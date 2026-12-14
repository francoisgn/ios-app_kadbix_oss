// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit
import Testing

/// LOT-014 part 1: entries, groups, history, moves, recycle bin (docs/lots/LOT-014-model-edits.md).
@Suite("Model edits")
struct DatabaseEditTests {
    static let earlier = KDBXTimestamp(secondsSinceYearOne: 63_900_000_000)
    static let now = KDBXTimestamp(secondsSinceYearOne: 63_900_000_100)
    static let later = KDBXTimestamp(secondsSinceYearOne: 63_900_000_200)

    static func entry(_ title: String, password: String = "pw", uuid: UUID = UUID()) -> Entry {
        Entry(uuid: uuid, fields: [
            EntryField(key: "Title", value: .plain(title)),
            EntryField(key: "Password", value: .protected(SecretBytes(Array(password.utf8))))
        ])
    }

    /// Root ─┬─ A (entry "a1") ─── B (entry "b1")
    ///       └─ entry "r1"
    struct Tree {
        var database: Database
        let root: UUID, groupA: UUID, groupB: UUID, rootEntry: UUID, entryA: UUID, entryB: UUID
    }

    static func tree(meta: Meta = Meta()) -> Tree {
        let ids = (0..<6).map { _ in UUID() }
        var groupB = Group(uuid: ids[2], name: "B")
        groupB.entries = [entry("b1", uuid: ids[5])]
        var groupA = Group(uuid: ids[1], name: "A")
        groupA.entries = [entry("a1", uuid: ids[4])]
        groupA.groups = [groupB]
        var root = Group(uuid: ids[0], name: "Root")
        root.entries = [entry("r1", uuid: ids[3])]
        root.groups = [groupA]
        let database = Database(
            formatVersion: .init(major: 4, minor: 0), meta: meta, root: root, deletedObjects: [], binaries: [],
            unknown: UnknownXML(), saveSettings: nil)
        return Tree(database: database, root: ids[0], groupA: ids[1], groupB: ids[2], rootEntry: ids[3],
                    entryA: ids[4], entryB: ids[5])
    }

    static func title(_ entry: Entry?) -> String? { entry?.field("Title")?.value.text }

    // MARK: Add

    @Test("Adding fills unset times with now and keeps the ones given")
    func addFillsTimes() throws {
        var tree = Self.tree()
        var entry = Self.entry("new")
        entry.times = Times(creation: Self.earlier)
        try tree.database.add(entry, to: tree.groupA, now: Self.now)
        let added = try #require(tree.database.entry(entry.uuid))
        #expect(added.times?.creation == Self.earlier)
        #expect(added.times?.lastModification == Self.now)
        #expect(added.times?.lastAccess == Self.now)
        #expect(added.times?.locationChanged == Self.now)
        #expect(tree.database.parent(ofEntry: entry.uuid) == tree.groupA)

        let group = Group(uuid: UUID(), name: "G")
        try tree.database.add(group, to: tree.root, now: Self.now)
        #expect(tree.database.group(group.uuid)?.times?.creation == Self.now)
        #expect(tree.database.parent(ofGroup: group.uuid) == tree.root)
    }

    @Test("Adding refuses a UUID in use, the zero UUID and an unknown parent, and changes nothing")
    func addRefusals() throws {
        var tree = Self.tree()
        let before = ModelDump.text(tree.database)
        #expect(throws: DatabaseEditError.uuidInUse(tree.entryB)) {
            try tree.database.add(Self.entry("dup", uuid: tree.entryB), to: tree.root, now: Self.now)
        }
        #expect(throws: DatabaseEditError.uuidInUse(tree.groupA)) {
            try tree.database.add(Group(uuid: tree.groupA), to: tree.root, now: Self.now)
        }
        #expect(throws: DatabaseEditError.zeroUUID) {
            try tree.database.add(Self.entry("zero", uuid: UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))),
                                  to: tree.root, now: Self.now)
        }
        var nested = Group(uuid: UUID())
        nested.entries = [Self.entry("dup inside", uuid: tree.entryB)]
        #expect(throws: DatabaseEditError.uuidInUse(tree.entryB)) {
            try tree.database.add(nested, to: tree.root, now: Self.now)
        }
        let unknown = UUID()
        #expect(throws: DatabaseEditError.unknownGroup(unknown)) {
            try tree.database.add(Self.entry("x"), to: unknown, now: Self.now)
        }
        #expect(ModelDump.text(tree.database) == before)
    }

    @Test("The public constructors make objects the edits accept")
    func publicConstructors() throws {
        var tree = Self.tree()
        let group = Group(name: "New")
        let entry = Entry(fields: [
            EntryField(key: "Title", value: .plain("t")), EntryField(key: "Password", value: .secret("s3"))
        ])
        #expect(group.uuid != entry.uuid && group.name == "New")
        try tree.database.add(group, to: tree.root, now: Self.now)
        try tree.database.add(entry, to: group.uuid, now: Self.now)
        let stored = try #require(tree.database.entry(entry.uuid))
        #expect(stored.field("Password")?.value.isProtected == true)
        let expected = EntryValue.protected(SecretBytes(Array("s3".utf8)))
        #expect(ModelDump.text(of: try #require(stored.field("Password")).value) == ModelDump.text(of: expected))
    }

    // MARK: Update and history

    @Test("Updating an entry appends the stored state to its history and keeps UUID, history and creation time")
    func updateSnapshots() throws {
        var tree = Self.tree()
        var stored = try #require(tree.database.entry(tree.entryA))
        stored.times = Times(creation: Self.earlier, lastModification: Self.earlier)
        stored.history = [Self.entry("a0", uuid: tree.entryA)]
        tree.database.replaceForTest(stored)

        var edited = Self.entry("a2")
        edited.uuid = tree.entryA
        edited.history = []
        try tree.database.update(edited, now: Self.now)

        let result = try #require(tree.database.entry(tree.entryA))
        #expect(Self.title(result) == "a2")
        #expect(result.history.map(Self.title) == ["a0", "a1"])
        #expect(result.history.allSatisfy { $0.history.isEmpty && $0.uuid == tree.entryA })
        #expect(result.times?.creation == Self.earlier)
        #expect(result.times?.lastModification == Self.now)
        #expect(result.history.last?.times?.lastModification == Self.earlier)
    }

    @Test("Updating an unknown entry is refused")
    func updateUnknown() {
        var tree = Self.tree()
        let entry = Self.entry("ghost")
        #expect(throws: DatabaseEditError.unknownEntry(entry.uuid)) { try tree.database.update(entry, now: Self.now) }
    }

    @Test("HistoryMaxItems keeps the newest items; -1 and absent keep all (G21)", arguments: [
        (Int32?.some(2), 2), (Int32?.some(0), 0), (Int32?.some(-1), 5), (Int32?.none, 5)
    ])
    func historyMaxItems(limit: Int32?, kept: Int) throws {
        var meta = Meta()
        meta.historyMaxItems = limit
        var tree = Self.tree(meta: meta)
        for step in 2...6 {
            var edited = Self.entry("a\(step)")
            edited.uuid = tree.entryA
            try tree.database.update(edited, now: Self.now)
        }
        let history = try #require(tree.database.entry(tree.entryA)).history
        #expect(history.count == kept)
        #expect(history.map(Self.title) == Array(["a1", "a2", "a3", "a4", "a5"].suffix(kept)))
    }

    @Test("HistoryMaxSize removes the oldest items until the estimate fits (G22)")
    func historyMaxSize() throws {
        // Each snapshot: "Title" (5) + "aN" (2) + "Password" (8) + 1000-byte password = 1015 bytes.
        var meta = Meta()
        meta.historyMaxSize = 2100
        var tree = Self.tree(meta: meta)
        let big = String(repeating: "x", count: 1000)
        var start = Self.entry("a1", password: big)
        start.uuid = tree.entryA
        tree.database.replaceForTest(start)
        for step in 2...4 {
            var edited = Self.entry("a\(step)", password: big)
            edited.uuid = tree.entryA
            try tree.database.update(edited, now: Self.now)
        }
        let history = try #require(tree.database.entry(tree.entryA)).history
        #expect(history.map(Self.title) == ["a2", "a3"])
        #expect(Database.historySize(history, pool: []) == 2030)
    }

    @Test("The size estimate counts fields, custom data, tags and referenced pool binaries (G22)")
    func historySizeEstimate() {
        var entry = Self.entry("ab", password: "cd")
        entry.tags = "t1;t2"
        entry.customData = [CustomDataItem(key: "k", value: "vv")]
        entry.binaries = [EntryBinary(key: "file", ref: 0), EntryBinary(key: "gone", ref: 9)]
        let pool = [InnerBinary(flags: 0, content: Array(repeating: 1, count: 100))]
        // Title 5 + ab 2 + Password 8 + cd 2 + tags 5 + k 1 + vv 2 + 100 (dangling ref: 0)
        #expect(Database.historySize([entry], pool: pool) == 125)
    }

    @Test("History items are deleted by index, with nothing logged")
    func removeHistory() throws {
        var tree = Self.tree()
        for step in 2...4 {
            var edited = Self.entry("a\(step)")
            edited.uuid = tree.entryA
            try tree.database.update(edited, now: Self.now)
        }
        try tree.database.removeHistory(of: tree.entryA, at: [0, 2])
        #expect(try #require(tree.database.entry(tree.entryA)).history.map(Self.title) == ["a2"])
        #expect(tree.database.deletedObjects.isEmpty)
        #expect(throws: DatabaseEditError.historyIndex(5)) { try tree.database.removeHistory(of: tree.entryA, at: [5]) }
    }

    @Test("Updating a group changes its fields and keeps its children")
    func updateGroup() throws {
        var tree = Self.tree()
        var edited = Group(uuid: tree.groupA, name: "A2")
        edited.notes = "n"
        try tree.database.update(edited, now: Self.now)
        let group = try #require(tree.database.group(tree.groupA))
        #expect(group.name == "A2" && group.notes == "n")
        #expect(group.entries.map(\.uuid) == [tree.entryA])
        #expect(group.groups.map(\.uuid) == [tree.groupB])
        #expect(group.times?.lastModification == Self.now)
    }

}
