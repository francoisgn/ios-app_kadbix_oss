// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit
import Testing

/// LOT-014 part 1: moves, deletes, the recycle bin, restore, round trip.
extension DatabaseEditTests {
    // MARK: Move

    @Test("Moving sets PreviousParentGroup and LocationChanged")
    func move() throws {
        var tree = Self.tree()
        try tree.database.moveEntry(tree.entryB, to: tree.root, now: Self.now)
        let entry = try #require(tree.database.entry(tree.entryB))
        #expect(tree.database.parent(ofEntry: tree.entryB) == tree.root)
        #expect(entry.previousParentGroup == tree.groupB)
        #expect(entry.times?.locationChanged == Self.now)

        try tree.database.moveGroup(tree.groupB, to: tree.root, now: Self.later)
        let group = try #require(tree.database.group(tree.groupB))
        #expect(tree.database.parent(ofGroup: tree.groupB) == tree.root)
        #expect(group.previousParentGroup == tree.groupA)
        #expect(group.times?.locationChanged == Self.later)
    }

    @Test("Moving a group into a later sibling lands in that sibling")
    func moveIntoLaterSibling() throws {
        var tree = Self.tree()
        let sibling = Group(uuid: UUID(), name: "C")
        try tree.database.add(sibling, to: tree.root, now: Self.now)
        try tree.database.moveGroup(tree.groupA, to: sibling.uuid, now: Self.later)
        #expect(tree.database.parent(ofGroup: tree.groupA) == sibling.uuid)
        #expect(tree.database.root.groups.map(\.uuid) == [sibling.uuid])
        #expect(tree.database.group(sibling.uuid)?.groups.map(\.uuid) == [tree.groupA])
    }

    @Test("Moving to the current parent changes nothing")
    func moveSameParent() throws {
        var tree = Self.tree()
        let before = ModelDump.text(tree.database)
        try tree.database.moveEntry(tree.entryA, to: tree.groupA, now: Self.now)
        try tree.database.moveGroup(tree.groupB, to: tree.groupA, now: Self.now)
        #expect(ModelDump.text(tree.database) == before)
    }

    @Test("Moving the root, or a group into itself or a descendant, is refused")
    func moveRefusals() throws {
        var tree = Self.tree()
        let before = ModelDump.text(tree.database)
        #expect(throws: DatabaseEditError.rootGroup) { try tree.database.moveGroup(tree.root, to: tree.groupA, now: Self.now) }
        #expect(throws: DatabaseEditError.intoOwnSubtree(tree.groupA)) {
            try tree.database.moveGroup(tree.groupA, to: tree.groupA, now: Self.now)
        }
        #expect(throws: DatabaseEditError.intoOwnSubtree(tree.groupA)) {
            try tree.database.moveGroup(tree.groupA, to: tree.groupB, now: Self.now)
        }
        let unknown = UUID()
        #expect(throws: DatabaseEditError.unknownEntry(unknown)) { try tree.database.moveEntry(unknown, to: tree.root, now: Self.now) }
        #expect(ModelDump.text(tree.database) == before)
    }

    // MARK: Delete, recycle bin, restore

    @Test("Deleting with no bin creates one under the root, named by the caller, then moves the object into it",
          arguments: [UUID?.none, UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)), UUID()])
    func deleteCreatesBin(recycleBin: UUID?) throws {
        var meta = Meta()
        meta.recycleBinUUID = recycleBin
        var tree = Self.tree(meta: meta)
        #expect(try tree.database.deleteEntry(tree.entryB, recycleBinName: "Bin", now: Self.now) == .recycled)
        let bin = try #require(tree.database.meta.recycleBinUUID)
        #expect(bin != recycleBin)
        #expect(tree.database.group(bin)?.name == "Bin")
        #expect(tree.database.parent(ofGroup: bin) == tree.root)
        #expect(tree.database.meta.recycleBinChanged == Self.now)
        #expect(tree.database.parent(ofEntry: tree.entryB) == bin)
        #expect(tree.database.entry(tree.entryB)?.previousParentGroup == tree.groupB)
        #expect(tree.database.deletedObjects.isEmpty)
    }

    @Test("Deleting a group moves its whole subtree into the existing bin")
    func deleteGroupToBin() throws {
        var tree = Self.tree()
        _ = try tree.database.deleteEntry(tree.rootEntry, recycleBinName: "Bin", now: Self.now)
        let bin = try #require(tree.database.meta.recycleBinUUID)
        #expect(try tree.database.deleteGroup(tree.groupA, recycleBinName: "Other", now: Self.later) == .recycled)
        #expect(tree.database.parent(ofGroup: tree.groupA) == bin)
        #expect(tree.database.group(tree.groupA)?.groups.map(\.uuid) == [tree.groupB])
        #expect(tree.database.group(bin)?.name == "Bin")
    }

    @Test("With the bin disabled, a delete removes the subtree and logs every object (S1)")
    func deleteForGood() throws {
        var meta = Meta()
        meta.recycleBinEnabled = false
        var tree = Self.tree(meta: meta)
        #expect(try tree.database.deleteGroup(tree.groupA, recycleBinName: "Bin", now: Self.now) == .deleted)
        #expect(tree.database.group(tree.groupA) == nil)
        #expect(tree.database.entry(tree.entryB) == nil)
        #expect(Set(tree.database.deletedObjects.map(\.uuid)) == [tree.groupA, tree.groupB, tree.entryA, tree.entryB])
        #expect(tree.database.deletedObjects.allSatisfy { $0.deletionTime == Self.now })
        #expect(tree.database.meta.recycleBinUUID == nil)
    }

    @Test("RecycleBinEnabled absent counts as enabled (G23)")
    func binEnabledByDefault() throws {
        var tree = Self.tree()
        #expect(tree.database.meta.recycleBinEnabled == nil)
        #expect(try tree.database.deleteEntry(tree.entryA, recycleBinName: "Bin", now: Self.now) == .recycled)
    }

    @Test("Deleting inside the bin removes for good; emptying the bin keeps the bin group")
    func deleteInsideBin() throws {
        var tree = Self.tree()
        _ = try tree.database.deleteEntry(tree.entryA, recycleBinName: "Bin", now: Self.now)
        #expect(try tree.database.deleteEntry(tree.entryA, recycleBinName: "Bin", now: Self.later) == .deleted)
        #expect(tree.database.deletedObjects.map(\.uuid) == [tree.entryA])

        _ = try tree.database.deleteGroup(tree.groupB, recycleBinName: "Bin", now: Self.now)
        _ = try tree.database.deleteEntry(tree.rootEntry, recycleBinName: "Bin", now: Self.now)
        let bin = try #require(tree.database.meta.recycleBinUUID)
        tree.database.emptyRecycleBin(now: Self.later)
        #expect(tree.database.group(bin)?.groups.isEmpty == true)
        #expect(tree.database.group(bin)?.entries.isEmpty == true)
        #expect(Set(tree.database.deletedObjects.map(\.uuid)) == [tree.entryA, tree.groupB, tree.entryB, tree.rootEntry])
        #expect(tree.database.entry(tree.rootEntry) == nil)
    }

    @Test("Deleting the root or the bin itself is refused")
    func deleteRefusals() throws {
        var tree = Self.tree()
        #expect(throws: DatabaseEditError.rootGroup) {
            try tree.database.deleteGroup(tree.root, recycleBinName: "Bin", now: Self.now)
        }
        _ = try tree.database.deleteEntry(tree.entryA, recycleBinName: "Bin", now: Self.now)
        let bin = try #require(tree.database.meta.recycleBinUUID)
        #expect(throws: DatabaseEditError.recycleBin) {
            try tree.database.deleteGroup(bin, recycleBinName: "Bin", now: Self.now)
        }
        try tree.database.moveGroup(bin, to: tree.groupB, now: Self.now)
        #expect(throws: DatabaseEditError.recycleBin) {
            try tree.database.deleteGroup(tree.groupA, recycleBinName: "Bin", now: Self.now)
        }
    }

    @Test("Restore goes back to the previous parent, or to the root when it is gone; refused outside the bin")
    func restore() throws {
        var tree = Self.tree()
        _ = try tree.database.deleteEntry(tree.entryB, recycleBinName: "Bin", now: Self.now)
        try tree.database.restoreEntry(tree.entryB, now: Self.later)
        #expect(tree.database.parent(ofEntry: tree.entryB) == tree.groupB)
        #expect(tree.database.entry(tree.entryB)?.times?.locationChanged == Self.later)

        _ = try tree.database.deleteEntry(tree.entryB, recycleBinName: "Bin", now: Self.now)
        var meta = tree.database.meta
        meta.recycleBinEnabled = false
        tree.database.meta = meta
        _ = try tree.database.deleteGroup(tree.groupA, recycleBinName: "Bin", now: Self.now)
        try tree.database.restoreEntry(tree.entryB, now: Self.later)
        #expect(tree.database.parent(ofEntry: tree.entryB) == tree.root)

        #expect(throws: DatabaseEditError.notInRecycleBin(tree.rootEntry)) {
            try tree.database.restoreEntry(tree.rootEntry, now: Self.later)
        }
    }

    @Test("Edits at the deepest group the save accepts run on a 512 KiB stack (Apple secondary threads)")
    func deepTree() throws {
        // The whole test on a 512 KiB stack: Swift Testing's own threads have that size on macOS, where a deep value
        // the test kept and released at its end crashed (signal 10) while Linux's 8 MiB threads hid it.
        try KDBXSaveTests.onSmallStack { try Self().deepTreeBody() }
    }

    func deepTreeBody() throws {
        // A chain of 4 096 groups (the largest read-back depth a save allows, KDBXSave), with an entry at the bottom.
        let depth = 4_096
        let leaf = Self.entry("deep")
        let uuids = (0..<depth).map { _ in UUID() }
        // Built in a closure, so the box holds the only reference to the deep tree once it returns: the edits then
        // work in place and nothing deep is copied, then freed by recursion (#191 tracks values an app keeps).
        let box: DeepBox = {
            var chain = Group(uuid: uuids[depth - 1])
            chain.entries = [leaf]
            for uuid in uuids.dropLast().reversed() {
                var parent = Group(uuid: uuid)
                parent.groups = [chain]
                chain = parent
            }
            return DeepBox(Database(
                formatVersion: .init(major: 4, minor: 0), meta: Meta(), root: chain, deletedObjects: [], binaries: [],
                unknown: UnknownXML(), saveSettings: nil))
        }()
        let titles = try KDBXSaveTests.onSmallStack { () -> [String?] in
            var edited = Self.entry("deeper")
            edited.uuid = leaf.uuid
            try box.database.update(edited, now: Self.now)
            try box.database.moveEntry(leaf.uuid, to: uuids[depth / 2], now: Self.now)
            _ = try box.database.deleteGroup(uuids[depth - 1], recycleBinName: "Bin", now: Self.now)
            let result = [Self.title(box.database.entry(leaf.uuid)), box.database.entry(leaf.uuid)?.history.first.flatMap(Self.title)]
            // Part 2: the update releases what the stored state referred to; the pool and the references stay as they are
            // until a save compacts its own copy (KDBX-NOTES G6).
            box.database.binaries = [InnerBinary(flags: 0, content: [1]), InnerBinary(flags: 0, content: [2])]
            var attached = try #require(box.database.entry(leaf.uuid))
            attached.binaries = [EntryBinary(key: "a", ref: 0), EntryBinary(key: "b", ref: 1)]
            box.database.replaceForTest(attached)
            box.database.meta.historyMaxItems = 0
            attached.binaries = [EntryBinary(key: "b", ref: 1)]
            try box.database.update(attached, now: Self.now)
            #expect(box.database.entry(leaf.uuid)?.binaries.map(\.ref) == [1])
            #expect(box.database.binaries.map(\.content) == [[1], [2]])
            #expect(box.database.releasedBinaries == [0, 1])
            // For good: the whole chain below the root leaves the tree and is freed on this thread.
            box.database.meta.recycleBinEnabled = false
            _ = try box.database.deleteGroup(uuids[1], recycleBinName: "Bin", now: Self.now)
            return result
        }
        #expect(titles == ["deeper", "deep"])
        // uuids[1] to uuids[depth - 2] (the deepest group went to the bin) and the leaf entry, moved halfway down.
        #expect(box.database.deletedObjects.count == depth - 1)
    }

    // MARK: Round trip

    @Test("Edits survive a save and a reopen (LOT-013)")
    func roundTrip() throws {
        var tree = Self.tree()
        tree.database.saveSettings = try KDBXSaveTests.settings()
        var edited = Self.entry("a2")
        edited.uuid = tree.entryA
        try tree.database.update(edited, now: Self.now)
        try tree.database.moveEntry(tree.rootEntry, to: tree.groupB, now: Self.now)
        var meta = tree.database.meta
        meta.recycleBinEnabled = false
        tree.database.meta = meta
        _ = try tree.database.deleteEntry(tree.entryB, recycleBinName: "Bin", now: Self.now)

        let key = try KDBXSaveTests.key()
        let saved = try KDBXDatabase.save(tree.database, key: key, options: .tests())
        let reopened = try KDBXDatabase.open(saved, key: key, options: .tests())
        #expect(try #require(reopened.entry(tree.entryA)).history.map(Self.title) == ["a1"])
        #expect(reopened.parent(ofEntry: tree.rootEntry) == tree.groupB)
        #expect(reopened.entry(tree.rootEntry)?.previousParentGroup == tree.root)
        #expect(reopened.deletedObjects.map(\.uuid) == [tree.entryB])
        #expect(reopened.entry(tree.entryB) == nil)
    }
}

extension Database {
    /// Puts an entry in place as is (no snapshot), for test setup.
    mutating func replaceForTest(_ entry: Entry) {
        guard let location = TreeIndex(root).entryLocation(entry.uuid) else { preconditionFailure("no entry \(entry.uuid)") }
        Self.modify(&root, path: location.group[...]) { $0.entries[location.index] = entry }
    }
}

/// Carries a database to and from the small-stack thread of `deepTree`.
final class DeepBox: @unchecked Sendable {
    var database: Database
    init(_ database: Database) { self.database = database }
}
