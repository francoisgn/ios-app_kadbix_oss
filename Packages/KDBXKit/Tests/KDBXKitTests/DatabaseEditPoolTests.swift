// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit
import Testing

/// LOT-014 part 2: attachments and the binary pool (docs/lots/LOT-014-model-edits.md, KDBX-NOTES G6). Pool indices stay
/// stable in memory; a binary an edit released is dropped from the saved file when nothing refers to it then.
@Suite("Model edits: attachments and the binary pool")
struct DatabaseEditPoolTests {
    static let now = DatabaseEditTests.now
    typealias Assets = DatabaseEditAssetTests

    /// A pool with no history kept and deletes for good, as most probes need.
    static func pool(_ contents: [[UInt8]]) -> DatabaseEditTests.Tree {
        var meta = Meta()
        meta.historyMaxItems = 0
        meta.recycleBinEnabled = false
        return Assets.withPool(contents, meta: meta)
    }

    /// `database` saved (LOT-013) and opened again.
    static func saved(_ database: Database) throws -> Database {
        var database = database
        database.saveSettings = try KDBXSaveTests.settings()
        let key = try KDBXSaveTests.key()
        return try KDBXDatabase.open(Data(try KDBXDatabase.save(database, key: key, options: .tests())), key: key, options: .tests())
    }

    static func refs(_ database: Database, _ entry: UUID) -> [Int] {
        (database.entry(entry)?.binaries ?? []).map(\.ref)
    }

    // MARK: Adding

    @Test("An attachment's content goes into the pool once per content and flag (G6)")
    func attachmentReference() {
        var tree = Assets.withPool([[9, 9]])
        let first = tree.database.attachmentReference([1, 2], protectInMemory: false)
        let same = tree.database.attachmentReference([1, 2], protectInMemory: false)
        let existing = tree.database.attachmentReference([9, 9], protectInMemory: false)
        let protected = tree.database.attachmentReference([1, 2], protectInMemory: true)
        #expect(first == 1 && same == 1 && existing == 0 && protected == 2)
        #expect(tree.database.binaries.map(\.protectInMemory) == [false, false, true])
    }

    // MARK: Stale references (review round 1 of #192)

    @Test("A copy read before another entry's binary is released keeps its own attachment")
    func staleCopyAfterDelete() throws {
        var tree = Self.pool([[10], [11], [12]])
        try Assets.attach(&tree, tree.entryB, [0])
        try Assets.attach(&tree, tree.entryA, [1])
        try Assets.attach(&tree, tree.rootEntry, [2])
        let copy = try #require(tree.database.entry(tree.entryA))
        _ = try tree.database.deleteEntry(tree.entryB, recycleBinName: "Bin", now: Self.now)
        try tree.database.update(copy, now: Self.now)
        #expect(tree.database.binaries.map(\.content) == [[10], [11], [12]])
        #expect(Assets.contents(tree.database, tree.entryA) == [[11]])

        let reopened = try Self.saved(tree.database)
        #expect(reopened.binaries.map(\.content) == [[11], [12]])
        #expect(Assets.contents(reopened, tree.entryA) == [[11]])
        #expect(Assets.contents(reopened, tree.rootEntry) == [[12]])
    }

    @Test("A copy read before its own history is removed keeps its attachment")
    func staleCopyAfterRemoveHistory() throws {
        var tree = Self.pool([[10], [11]])
        var entry = try #require(tree.database.entry(tree.entryA))
        var item = entry
        item.binaries = [EntryBinary(key: "old", ref: 0)]
        entry.history = [item]
        entry.binaries = [EntryBinary(key: "new", ref: 1)]
        tree.database.replaceForTest(entry)
        let copy = try #require(tree.database.entry(tree.entryA))
        try tree.database.removeHistory(of: tree.entryA, at: [0])
        try tree.database.update(copy, now: Self.now)
        #expect(Assets.contents(tree.database, tree.entryA) == [[11]])

        let reopened = try Self.saved(tree.database)
        #expect(reopened.binaries.map(\.content) == [[11]])
        #expect(Assets.contents(reopened, tree.entryA) == [[11]])
    }

    @Test("A reference from attachmentReference held across another edit still names its content")
    func heldReference() throws {
        var tree = Self.pool([[10], [11]])
        try Assets.attach(&tree, tree.entryB, [0])
        let ref = tree.database.attachmentReference([12], protectInMemory: false)
        _ = try tree.database.deleteEntry(tree.entryB, recycleBinName: "Bin", now: Self.now)
        var edited = try #require(tree.database.entry(tree.entryA))
        edited.binaries = [EntryBinary(key: "new", ref: ref)]
        try tree.database.update(edited, now: Self.now)
        #expect(Assets.contents(tree.database, tree.entryA) == [[12]])

        // [11] was unreferenced when read and never released: it stays (G6); [10] was released: it goes.
        let reopened = try Self.saved(tree.database)
        #expect(reopened.binaries.map(\.content) == [[11], [12]])
        #expect(Assets.contents(reopened, tree.entryA) == [[12]])
    }

    // MARK: Dropping at save

    @Test("A binary an edit released is dropped at save when unused; one unreferenced on read stays (G6)")
    func dropOrphans() throws {
        // Pool: 0 unreferenced on read, 1 used by entry A only, 2 used by A and B, 3 used by B.
        var tree = Self.pool([[0], [1], [2], [3]])
        try Assets.attach(&tree, tree.entryA, [1, 2])
        try Assets.attach(&tree, tree.entryB, [2, 3])

        var edited = try #require(tree.database.entry(tree.entryA))
        edited.binaries = [EntryBinary(key: "f1", ref: 2)]
        try tree.database.update(edited, now: Self.now)
        var reopened = try Self.saved(tree.database)
        #expect(reopened.binaries.map(\.content) == [[0], [2], [3]])
        #expect(Assets.contents(reopened, tree.entryA) == [[2]])
        #expect(Assets.contents(reopened, tree.entryB) == [[2], [3]])

        _ = try tree.database.deleteEntry(tree.entryB, recycleBinName: "Bin", now: Self.now)
        #expect(tree.database.binaries.count == 4)
        #expect(Self.refs(tree.database, tree.entryA) == [2])
        reopened = try Self.saved(tree.database)
        #expect(reopened.binaries.map(\.content) == [[0], [2]])
        #expect(Assets.contents(reopened, tree.entryA) == [[2]])
    }

    @Test("A binary still used by a history item is kept until that item goes")
    func historyKeepsBinary() throws {
        var tree = Assets.withPool([[1]])
        try Assets.attach(&tree, tree.entryA, [0])
        var edited = try #require(tree.database.entry(tree.entryA))
        edited.binaries = []
        try tree.database.update(edited, now: Self.now)
        let kept = try Self.saved(tree.database)
        #expect(kept.binaries.map(\.content) == [[1]])
        #expect(kept.entry(tree.entryA)?.history.first.flatMap { $0.binaries.first }.flatMap(kept.binary)?.content == [1])

        try tree.database.removeHistory(of: tree.entryA, at: [0])
        #expect(try Self.saved(tree.database).binaries.isEmpty)
    }

    @Test("An update releases the binaries of the history items its limits trim")
    func trimmedHistoryReleases() throws {
        var tree = Assets.withPool([[1]])
        var entry = try #require(tree.database.entry(tree.entryA))
        var item = entry
        item.binaries = [EntryBinary(key: "old", ref: 0)]
        entry.history = [item]
        tree.database.replaceForTest(entry)
        tree.database.meta.historyMaxItems = 0
        try tree.database.update(entry, now: Self.now)
        #expect(try Self.saved(tree.database).binaries.isEmpty)
    }

    @Test("References in history items are renumbered in the saved file")
    func historyRenumbered() throws {
        var tree = Assets.withPool([[1], [2]])
        tree.database.meta.recycleBinEnabled = false
        try Assets.attach(&tree, tree.entryB, [0])
        try Assets.attach(&tree, tree.entryA, [1])
        var edited = try #require(tree.database.entry(tree.entryA))
        edited.binaries = []
        try tree.database.update(edited, now: Self.now)
        _ = try tree.database.deleteEntry(tree.entryB, recycleBinName: "Bin", now: Self.now)
        let reopened = try Self.saved(tree.database)
        let item = try #require(reopened.entry(tree.entryA)?.history.first)
        #expect(reopened.binaries.map(\.content) == [[2]])
        #expect(item.binaries.map(\.ref) == [0])
    }

    @Test("Emptying the bin releases the binaries only its objects used")
    func emptyBinDropsBinaries() throws {
        var tree = Assets.withPool([[1], [2]])
        try Assets.attach(&tree, tree.entryA, [0])
        try Assets.attach(&tree, tree.entryB, [1])
        _ = try tree.database.deleteGroup(tree.groupB, recycleBinName: "Bin", now: Self.now)
        #expect(try Self.saved(tree.database).binaries.count == 2)
        tree.database.emptyRecycleBin(now: Self.now)
        let reopened = try Self.saved(tree.database)
        #expect(reopened.binaries.map(\.content) == [[1]])
        #expect(Assets.contents(reopened, tree.entryA) == [[1]])
    }

    @Test("At save, references are renumbered in root entries, every sibling group, and a dangling one keeps its distance")
    func renumberedEverywhere() throws {
        // Root (r1) ─┬─ A (a1) ─── B (b1)
        //            └─ C (c1)
        var tree = Self.pool([[0], [1], [2], [3]])
        let groupC = Group(name: "C")
        try tree.database.add(groupC, to: tree.root, now: Self.now)
        let entryC = DatabaseEditTests.entry("c1")
        try tree.database.add(entryC, to: groupC.uuid, now: Self.now)
        try Assets.attach(&tree, tree.entryB, [0])
        try Assets.attach(&tree, tree.rootEntry, [1])
        try Assets.attach(&tree, entryC.uuid, [2])
        try Assets.attach(&tree, tree.entryA, [3, 6])
        _ = try tree.database.deleteEntry(tree.entryB, recycleBinName: "Bin", now: Self.now)

        let reopened = try Self.saved(tree.database)
        #expect(reopened.binaries.map(\.content) == [[1], [2], [3]])
        #expect(Self.refs(reopened, tree.rootEntry) == [0])
        #expect(Self.refs(reopened, entryC.uuid) == [1])
        // 6 was 2 past the end of a 4-binary pool; it stays 2 past the end of a 3-binary one.
        #expect(Self.refs(reopened, tree.entryA) == [2, 5])
    }

    @Test("A negative reference (never read from a file) is left as is by the save copy's compaction")
    func negativeReference() throws {
        var tree = Self.pool([[0], [1]])
        try Assets.attach(&tree, tree.entryB, [0])
        try Assets.attach(&tree, tree.entryA, [1, -1])
        _ = try tree.database.deleteEntry(tree.entryB, recycleBinName: "Bin", now: Self.now)
        var copy = tree.database
        copy.compactPool()
        #expect(copy.binaries.map(\.content) == [[1]])
        #expect(Self.refs(copy, tree.entryA) == [0, -1])
    }

    @Test("A released binary before one only a nested history item holds is dropped; the nested reference is renumbered")
    func nestedHistoryRenumbered() throws {
        // CodeRabbit on #192: fails if the save skips compaction or the remap of a history item's own history.
        var tree = Self.pool([[1], [2]])
        try Assets.attach(&tree, tree.rootEntry, [0])
        var entry = try #require(tree.database.entry(tree.entryA))
        var nested = entry
        nested.binaries = [EntryBinary(key: "nested", ref: 1)]
        var outer = entry
        outer.history = [nested]
        entry.history = [outer]
        tree.database.replaceForTest(entry)
        _ = try tree.database.deleteEntry(tree.rootEntry, recycleBinName: "Bin", now: Self.now)

        let reopened = try Self.saved(tree.database)
        #expect(reopened.binaries.map(\.content) == [[2]])
        let item = try #require(reopened.entry(tree.entryA)?.history.first?.history.first)
        #expect(item.binaries.map(\.ref) == [0])
        #expect(item.binaries.first.flatMap(reopened.binary)?.content == [2])
    }
}
