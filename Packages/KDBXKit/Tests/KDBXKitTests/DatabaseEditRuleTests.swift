// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit
import Testing

// LOT-014 part 1: rules a first mutation pass left untested (review of PR #190), each pinned by its own test.
extension DatabaseEditTests {
    /// The tree as text, in document order, with the bin and the deletion log: equal before and after a refused edit.
    static func dump(_ database: Database) -> [String] {
        var lines = ["bin \(database.meta.recycleBinUUID?.uuidString ?? "-")"]
        lines += database.deletedObjects.map { "deleted \($0.uuid)" }
        var pending = [database.root]
        while let group = pending.popLast() {
            lines.append("group \(group.uuid) \(group.name) \(group.times?.lastModification?.secondsSinceYearOne ?? 0)")
            lines += group.entries.map { "entry \($0.uuid) \(title($0) ?? "") \($0.history.count)" }
            pending += group.groups.reversed()
        }
        return lines
    }

    // MARK: History

    @Test("HistoryMaxSize -1 and absent keep every item (G21)", arguments: [Int64(-1), nil])
    func historyMaxSizeUnlimited(limit: Int64?) throws {
        var meta = Meta()
        meta.historyMaxSize = limit
        var tree = Self.tree(meta: meta)
        for step in 2...4 {
            var edited = Self.entry("a\(step)", password: String(repeating: "x", count: 1000))
            edited.uuid = tree.entryA
            try tree.database.update(edited, now: Self.now)
        }
        #expect(try #require(tree.database.entry(tree.entryA)).history.count == 3)
    }

    @Test("A history index equal to the count is refused, and nothing changes")
    func removeHistoryAtCount() throws {
        var tree = Self.tree()
        var edited = Self.entry("a2")
        edited.uuid = tree.entryA
        try tree.database.update(edited, now: Self.now)
        #expect(throws: DatabaseEditError.historyIndex(1)) { try tree.database.removeHistory(of: tree.entryA, at: [0, 1]) }
        #expect(try #require(tree.database.entry(tree.entryA)).history.count == 1)
    }

    // MARK: Update

    @Test("Updating keeps creation time and where the object is, even from a copy read before a move")
    func updateKeepsCreationAndLocation() throws {
        var tree = Self.tree()
        tree.database.root.groups[0].times = Times(creation: Self.earlier)
        // Read from a file, an entry or a group carries its own `LocationChanged`: the stale copies do too.
        tree.database.root.groups[0].groups[0].times = Times(creation: Self.earlier, locationChanged: Self.earlier)
        tree.database.root.groups[0].entries[0].times = Times(creation: Self.earlier, locationChanged: Self.earlier)
        var staleGroup = try #require(tree.database.group(tree.groupB))
        let staleEntry = try #require(tree.database.entry(tree.entryA))
        try tree.database.moveGroup(tree.groupB, to: tree.root, now: Self.now)
        try tree.database.moveEntry(tree.entryA, to: tree.root, now: Self.now)

        var editedA = Group(uuid: tree.groupA, name: "A2")
        editedA.times = Times(creation: Self.later)
        try tree.database.update(editedA, now: Self.later)
        #expect(tree.database.group(tree.groupA)?.times?.creation == Self.earlier)

        staleGroup.name = "B2"
        try tree.database.update(staleGroup, now: Self.later)
        let groupB = try #require(tree.database.group(tree.groupB))
        #expect(groupB.name == "B2" && groupB.previousParentGroup == tree.groupA)
        #expect(groupB.times?.locationChanged == Self.now)

        var entry = staleEntry
        entry.fields[0] = EntryField(key: "Title", value: .plain("a2"))
        try tree.database.update(entry, now: Self.later)
        let updated = try #require(tree.database.entry(tree.entryA))
        #expect(Self.title(updated) == "a2" && updated.previousParentGroup == tree.groupA)
        #expect(updated.times?.locationChanged == Self.now)
    }

    // MARK: Add

    @Test("Adding a group whose subtree repeats a UUID is refused, and nothing changes")
    func addDuplicateInside() throws {
        var tree = Self.tree()
        let shared = UUID()
        var twoEntries = Group(name: "dup")
        twoEntries.entries = [Self.entry("x", uuid: shared), Self.entry("y", uuid: shared)]
        var groupAndEntry = Group(name: "dup2")
        groupAndEntry.entries = [Self.entry("x", uuid: shared)]
        groupAndEntry.groups = [Group(uuid: shared, name: "same")]
        var twoGroups = Group(name: "dup3")
        twoGroups.groups = [Group(uuid: shared, name: "one"), Group(uuid: shared, name: "two")]
        var ownUUID = Group(name: "dup4")
        ownUUID.entries = [Self.entry("x", uuid: ownUUID.uuid)]
        let cases = [(twoEntries, shared), (groupAndEntry, shared), (twoGroups, shared), (ownUUID, ownUUID.uuid)]
        let before = Self.dump(tree.database)
        for (group, repeated) in cases {
            #expect(throws: DatabaseEditError.uuidInUse(repeated)) { try tree.database.add(group, to: tree.root, now: Self.now) }
        }
        #expect(Self.dump(tree.database) == before)
    }

    // MARK: Delete and recycle bin

    @Test("A RecycleBinUUID naming the root names no bin: deletes recycle into a new bin, emptying removes nothing")
    func rootIsNoBin() throws {
        var meta = Meta()
        var tree = Self.tree(meta: meta)
        meta.recycleBinUUID = tree.root
        tree.database.meta = meta
        tree.database.emptyRecycleBin(now: Self.now)
        #expect(tree.database.entry(tree.entryA) != nil && tree.database.deletedObjects.isEmpty)
        #expect(try tree.database.deleteEntry(tree.entryA, recycleBinName: "Bin", now: Self.now) == .recycled)
        let bin = try #require(tree.database.meta.recycleBinUUID)
        #expect(bin != tree.root && tree.database.parent(ofEntry: tree.entryA) == bin)
        #expect(tree.database.group(tree.groupB) != nil)
    }

    @Test("A delete for good logs the subtree in document order (S1)")
    func deletionLogOrder() throws {
        var meta = Meta()
        meta.recycleBinEnabled = false
        var tree = Self.tree(meta: meta)
        let entryC = Self.entry("c1")
        var groupC = Group(name: "C")
        groupC.entries = [entryC]
        try tree.database.add(groupC, to: tree.groupA, now: Self.now)
        try tree.database.deleteGroup(tree.groupA, recycleBinName: "Bin", now: Self.now)
        #expect(tree.database.deletedObjects.map(\.uuid) ==
            [tree.groupA, tree.entryA, tree.groupB, tree.entryB, groupC.uuid, entryC.uuid])
    }

    @Test("Emptying the bin logs its entries, then its groups in document order (S1)")
    func emptyBinLogOrder() throws {
        var tree = Self.tree()
        try tree.database.deleteGroup(tree.groupB, recycleBinName: "Bin", now: Self.now)
        try tree.database.deleteGroup(tree.groupA, recycleBinName: "Bin", now: Self.now)
        try tree.database.deleteEntry(tree.rootEntry, recycleBinName: "Bin", now: Self.now)
        tree.database.emptyRecycleBin(now: Self.later)
        #expect(tree.database.deletedObjects.map(\.uuid) ==
            [tree.rootEntry, tree.groupB, tree.entryB, tree.groupA, tree.entryA])
    }

    @Test("Refused deletes change nothing")
    func deleteAllOrNothing() throws {
        var tree = Self.tree()
        try tree.database.deleteEntry(tree.rootEntry, recycleBinName: "Bin", now: Self.now)
        let bin = try #require(tree.database.meta.recycleBinUUID)
        let before = Self.dump(tree.database)
        #expect(throws: DatabaseEditError.rootGroup) { try tree.database.deleteGroup(tree.root, recycleBinName: "Bin", now: Self.later) }
        #expect(throws: DatabaseEditError.recycleBin) { try tree.database.deleteGroup(bin, recycleBinName: "Bin", now: Self.later) }
        #expect(throws: DatabaseEditError.unknownEntry(bin)) { try tree.database.deleteEntry(bin, recycleBinName: "Bin", now: Self.later) }
        #expect(Self.dump(tree.database) == before)
    }

    @Test("In a group inside the bin, a delete is final and a restore goes out of the bin")
    func nestedInBin() throws {
        var tree = Self.tree()
        try tree.database.deleteEntry(tree.entryA, recycleBinName: "Bin", now: Self.now)
        try tree.database.deleteGroup(tree.groupA, recycleBinName: "Bin", now: Self.now)
        // entryA's previous parent, A, is now in the bin: restore goes to the root.
        try tree.database.restoreEntry(tree.entryA, now: Self.later)
        #expect(tree.database.parent(ofEntry: tree.entryA) == tree.root)
        // entryB sits in B, inside A, inside the bin.
        try tree.database.restoreEntry(tree.entryB, now: Self.later)
        #expect(tree.database.parent(ofEntry: tree.entryB) == tree.root)
        try tree.database.restoreGroup(tree.groupA, now: Self.later)
        #expect(tree.database.parent(ofGroup: tree.groupA) == tree.root)
        try tree.database.deleteGroup(tree.groupA, recycleBinName: "Bin", now: Self.later)
        #expect(try tree.database.deleteGroup(tree.groupB, recycleBinName: "Bin", now: Self.later) == .deleted)
    }

    @Test("A restored group goes back to its previous parent")
    func restoreGroup() throws {
        var tree = Self.tree()
        try tree.database.deleteGroup(tree.groupB, recycleBinName: "Bin", now: Self.now)
        try tree.database.restoreGroup(tree.groupB, now: Self.later)
        #expect(tree.database.parent(ofGroup: tree.groupB) == tree.groupA)
        #expect(tree.database.entry(tree.entryB) != nil)
    }
}
