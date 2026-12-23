// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit
import Testing

/// LOT-014 part 2, review round 2 of #192: binaries `attachmentReference` hands out, and reference walks through every
/// entry, every group and history at any depth (docs/lots/LOT-014-model-edits.md, KDBX-NOTES G6, G25).
@Suite("Model edits: handed-out binaries and reference walks")
struct DatabaseEditPoolRefTests {
    static let now = DatabaseEditTests.now
    typealias Assets = DatabaseEditAssetTests
    typealias Pool = DatabaseEditPoolTests

    // MARK: Handed-out binaries

    @Test("A binary attachmentReference appends and nothing attaches is dropped at save (review round 2 of #192)")
    func unusedReferenceDropped() throws {
        var tree = Pool.pool([[10]])
        #expect(tree.database.attachmentReference([77], protectInMemory: false) == 1)
        // [10] was unreferenced when read and never released: it stays (G6); [77] was never attached: it goes.
        #expect(try Pool.saved(tree.database).binaries.map(\.content) == [[10]])
    }

    @Test("A released binary offered again and not attached is still dropped, also on the next save")
    func reofferedThenCancelled() throws {
        var tree = Pool.pool([[10]])
        try Assets.attach(&tree, tree.entryA, [0])
        var edited = try #require(tree.database.entry(tree.entryA))
        edited.binaries = []
        try tree.database.update(edited, now: Self.now)
        #expect(tree.database.attachmentReference([10], protectInMemory: false) == 0)
        var reopened = try Pool.saved(tree.database)
        #expect(reopened.binaries.isEmpty)
        reopened.saveSettings = try KDBXSaveTests.settings()
        #expect(try Pool.saved(reopened).binaries.isEmpty)
    }

    @Test("A binary offered by attachmentReference and then attached is kept, a released one handed out again too")
    func offeredThenAttached() throws {
        var tree = Pool.pool([[10]])
        try Assets.attach(&tree, tree.entryB, [0])
        _ = try tree.database.deleteEntry(tree.entryB, recycleBinName: "Bin", now: Self.now)
        let again = tree.database.attachmentReference([10], protectInMemory: false)
        let fresh = tree.database.attachmentReference([11], protectInMemory: false)
        #expect(again == 0 && fresh == 1)
        var edited = try #require(tree.database.entry(tree.entryA))
        edited.binaries = [EntryBinary(key: "again", ref: again), EntryBinary(key: "fresh", ref: fresh)]
        try tree.database.update(edited, now: Self.now)
        let reopened = try Pool.saved(tree.database)
        #expect(reopened.binaries.map(\.content) == [[10], [11]])
        #expect(Assets.contents(reopened, tree.entryA) == [[10], [11]])
    }

    @Test("A binary unreferenced when read, handed out and not attached, stays (G6)")
    func readUnreferencedOfferedStays() throws {
        var tree = Pool.pool([[10]])
        #expect(tree.database.attachmentReference([10], protectInMemory: false) == 0)
        #expect(try Pool.saved(tree.database).binaries.map(\.content) == [[10]])
    }

    @Test("A dangling reference is not renumbered when a binary is appended: it names the new one (KDBX-NOTES G25)")
    func danglingNamesAppended() throws {
        var tree = Pool.pool([[10]])
        try Assets.attach(&tree, tree.entryA, [1])
        #expect(Assets.contents(tree.database, tree.entryA) == [[]])
        #expect(tree.database.attachmentReference([66, 66], protectInMemory: false) == 1)
        #expect(Assets.contents(tree.database, tree.entryA) == [[66, 66]])
        let reopened = try Pool.saved(tree.database)
        #expect(reopened.binaries.map(\.content) == [[10], [66, 66]])
        #expect(Assets.contents(reopened, tree.entryA) == [[66, 66]])
    }

    // MARK: Reference walks (review round 2 of #192)

    @Test("A binary only a history item's own history item refers to is kept at save")
    func nestedHistoryKeepsBinary() throws {
        var tree = Pool.pool([[10], [11]])
        var entry = try #require(tree.database.entry(tree.entryA))
        var nested = entry
        nested.binaries = [EntryBinary(key: "nested", ref: 0)]
        var outer = entry
        outer.history = [nested]
        var removed = entry
        removed.binaries = [EntryBinary(key: "removed", ref: 0)]
        entry.history = [outer, removed]
        entry.binaries = [EntryBinary(key: "current", ref: 1)]
        tree.database.replaceForTest(entry)
        try tree.database.removeHistory(of: tree.entryA, at: [1])

        let reopened = try Pool.saved(tree.database)
        #expect(reopened.binaries.map(\.content) == [[10], [11]])
        let item = try #require(reopened.entry(tree.entryA)?.history.first?.history.first)
        #expect(item.binaries.first.flatMap(reopened.binary)?.content == [10])
    }

    @Test("A released binary still referenced from a second sibling group is kept at save")
    func secondSiblingKeepsBinary() throws {
        // Root ─┬─ A ─── B (b1, deleted for good)
        //       └─ C (c1)
        var tree = Pool.pool([[10]])
        let groupC = Group(name: "C")
        try tree.database.add(groupC, to: tree.root, now: Self.now)
        let entryC = DatabaseEditTests.entry("c1")
        try tree.database.add(entryC, to: groupC.uuid, now: Self.now)
        try Assets.attach(&tree, tree.entryB, [0])
        try Assets.attach(&tree, entryC.uuid, [0])
        _ = try tree.database.deleteEntry(tree.entryB, recycleBinName: "Bin", now: Self.now)
        let reopened = try Pool.saved(tree.database)
        #expect(reopened.binaries.map(\.content) == [[10]])
        #expect(Assets.contents(reopened, entryC.uuid) == [[10]])
    }

    @Test("A released binary still referenced by a group's second entry is kept at save")
    func secondEntryKeepsBinary() throws {
        var tree = Pool.pool([[10]])
        let second = DatabaseEditTests.entry("r2")
        try tree.database.add(second, to: tree.root, now: Self.now)
        try Assets.attach(&tree, tree.entryB, [0])
        try Assets.attach(&tree, second.uuid, [0])
        _ = try tree.database.deleteEntry(tree.entryB, recycleBinName: "Bin", now: Self.now)
        let reopened = try Pool.saved(tree.database)
        #expect(reopened.binaries.map(\.content) == [[10]])
        #expect(Assets.contents(reopened, second.uuid) == [[10]])
    }

    @Test("A released binary used only by the middle one of three entries, or of three history items, is kept")
    func middleItemsKeepBinary() throws {
        // The walks visit every entry and every history item, not only the first or the last (review round 3 of #192).
        var tree = Pool.pool([[10], [11]])
        let second = DatabaseEditTests.entry("r2"), third = DatabaseEditTests.entry("r3")
        try tree.database.add(second, to: tree.root, now: Self.now)
        try tree.database.add(third, to: tree.root, now: Self.now)
        try Assets.attach(&tree, second.uuid, [0])
        var entryA = try #require(tree.database.entry(tree.entryA))
        let plain = entryA
        var holding = entryA
        holding.binaries = [EntryBinary(key: "h", ref: 1)]
        entryA.history = [plain, holding, plain]
        tree.database.replaceForTest(entryA)
        try Assets.attach(&tree, tree.entryB, [0, 1])
        _ = try tree.database.deleteEntry(tree.entryB, recycleBinName: "Bin", now: Self.now)

        let reopened = try Pool.saved(tree.database)
        #expect(reopened.binaries.map(\.content) == [[10], [11]])
        #expect(Assets.contents(reopened, second.uuid) == [[10]])
        let history = try #require(reopened.entry(tree.entryA)).history
        #expect(history.count == 3)
        #expect(history[1].binaries.compactMap { reopened.binary($0)?.content } == [[11]])
    }
}
