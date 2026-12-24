// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit
import Testing

// LOT-014 part 1: the reader refuses no UUID shared by a group and an entry; edits still reach every object of such a
// tree (review round 2 of PR #190). Groups and entries are looked up in separate tables, so each one stays reachable.
extension DatabaseEditTests {
    /// Reads, updates and deletes `held` and `deep`, two entries under a group whose UUID an entry also has.
    static func checkReachable(_ database: inout Database, held: UUID, deep: UUID) throws {
        var edited = try #require(database.entry(held))
        edited.fields[0] = EntryField(key: "Title", value: .plain("edited"))
        try database.update(edited, now: now)
        #expect(title(database.entry(held)) == "edited")
        #expect(try database.deleteEntry(deep, recycleBinName: "Bin", now: now) == .recycled)
        #expect(database.parent(ofEntry: deep) == database.meta.recycleBinUUID)
    }

    @Test("A UUID two deleted objects share (malformed file) is logged once in DeletedObjects, in document order (#196)")
    func sharedUUIDLoggedOnce() throws {
        var tree = Self.tree()
        tree.database.meta.recycleBinEnabled = false
        // A second entry with b1's UUID in B, and a group in A with a1's UUID.
        tree.database.root.groups[0].groups[0].entries.append(Self.entry("b1 again", uuid: tree.entryB))
        tree.database.root.groups[0].groups.append(Group(uuid: tree.entryA, name: "a1 group"))
        #expect(try tree.database.deleteGroup(tree.groupA, recycleBinName: "Bin", now: Self.now) == .deleted)
        #expect(tree.database.deletedObjects.map(\.uuid) == [tree.groupA, tree.entryA, tree.groupB, tree.entryB])
    }

    @Test("A group with an entry's UUID, found after that entry, is still indexed with what it holds")
    func groupAfterEntryWithSameUUID() throws {
        var tree = Self.tree()
        // The root's entries are indexed before its subgroups: the entry r1 comes first, then a group with its UUID.
        let held = Self.entry("s1"), deep = Self.entry("s2")
        var child = Group(name: "SC")
        child.entries = [deep]
        var shared = Group(uuid: tree.rootEntry, name: "S")
        shared.entries = [held]
        shared.groups = [child]
        tree.database.root.groups.append(shared)
        #expect(tree.database.group(tree.rootEntry)?.name == "S")
        #expect(Self.title(tree.database.entry(tree.rootEntry)) == "r1")
        try Self.checkReachable(&tree.database, held: held.uuid, deep: deep.uuid)
    }

    @Test("An entry with a group's UUID, found after that group, is still indexed")
    func entryAfterGroupWithSameUUID() throws {
        var tree = Self.tree()
        // A group's entries are indexed when the group is walked, after the group itself: an entry of B with A's UUID
        // comes after A.
        let echo = Self.entry("echo", uuid: tree.groupA)
        tree.database.root.groups[0].groups[0].entries.append(echo)
        #expect(tree.database.group(tree.groupA)?.name == "A")
        #expect(Self.title(tree.database.entry(tree.groupA)) == "echo")
        try Self.checkReachable(&tree.database, held: tree.groupA, deep: tree.entryB)
        #expect(tree.database.parent(ofGroup: tree.groupB) == tree.groupA && Self.title(tree.database.entry(tree.entryA)) == "a1")
    }

    /// The tree, with a group "S" under A that has the UUID of the root entry "r1".
    static func sharedUUIDTree() -> (tree: Tree, shared: UUID) {
        var tree = Self.tree()
        tree.database.root.groups[0].groups.append(Group(uuid: tree.rootEntry, name: "S"))
        return (tree, tree.rootEntry)
    }

    @Test("A group in the bin is restored when an entry outside the bin has its UUID (#195)")
    func restoreGroupSharingUUIDWithEntryOutsideBin() throws {
        var (tree, shared) = Self.sharedUUIDTree()
        #expect(try tree.database.deleteGroup(shared, recycleBinName: "Bin", now: Self.now) == .recycled)
        try tree.database.restoreGroup(shared, now: Self.later)
        #expect(tree.database.parent(ofGroup: shared) == tree.groupA)
        #expect(tree.database.parent(ofEntry: shared) == tree.root)
    }

    @Test("A group and an entry with one UUID, both in the bin, are each restored by kind (#195)")
    func restoreSharedUUIDBothInBin() throws {
        var (tree, shared) = Self.sharedUUIDTree()
        #expect(try tree.database.deleteEntry(shared, recycleBinName: "Bin", now: Self.now) == .recycled)
        #expect(try tree.database.deleteGroup(shared, recycleBinName: "Bin", now: Self.now) == .recycled)
        let bin = try #require(tree.database.meta.recycleBinUUID)
        try tree.database.restoreGroup(shared, now: Self.later)
        #expect(tree.database.parent(ofGroup: shared) == tree.groupA)
        #expect(tree.database.parent(ofEntry: shared) == bin)
        try tree.database.restoreEntry(shared, now: Self.later)
        #expect(tree.database.parent(ofEntry: shared) == tree.root)
        #expect(tree.database.parent(ofGroup: shared) == tree.groupA)
    }

    @Test("Each restore names its own kind: a UUID only a group has is no entry to restore, and the reverse (#195)")
    func restoreByKindRefusals() throws {
        var tree = Self.tree()
        _ = try tree.database.deleteGroup(tree.groupB, recycleBinName: "Bin", now: Self.now)
        _ = try tree.database.deleteEntry(tree.rootEntry, recycleBinName: "Bin", now: Self.now)
        let before = Self.dump(tree.database)
        #expect(throws: DatabaseEditError.unknownEntry(tree.groupB)) { try tree.database.restoreEntry(tree.groupB, now: Self.later) }
        #expect(throws: DatabaseEditError.unknownGroup(tree.rootEntry)) { try tree.database.restoreGroup(tree.rootEntry, now: Self.later) }
        #expect(throws: DatabaseEditError.notInRecycleBin(tree.root)) { try tree.database.restoreGroup(tree.root, now: Self.later) }
        #expect(throws: DatabaseEditError.notInRecycleBin(tree.groupA)) { try tree.database.restoreGroup(tree.groupA, now: Self.later) }
        #expect(Self.dump(tree.database) == before)
    }
}
