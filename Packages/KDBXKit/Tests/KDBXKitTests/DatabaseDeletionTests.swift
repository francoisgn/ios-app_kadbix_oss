// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit
import Testing

/// #299: what a delete does and to how much, said before it is done; what is never deleted.
@Suite("Deletion: what goes, where, and what stays")
struct DatabaseDeletionTests {
    typealias Base = DatabaseEditTests
    typealias Fixture = DatabasePlacesTests.Fixture
    static let now = Base.now

    static func groupTarget(_ uuid: UUID) -> DeletionTarget { .object(.group(uuid)) }
    static func entryTarget(_ uuid: UUID) -> DeletionTarget { .object(.entry(uuid)) }

    /// The plan is what `delete` returns and does; on a refusal both throw it and nothing changes.
    static func refused(_ database: Database, _ target: DeletionTarget, _ refusal: DeletionRefusal) {
        var copy = database
        #expect(throws: refusal) { try copy.deletion(of: target) }
        #expect(throws: refusal) { try copy.delete(target, recycleBinName: "New", now: now) }
        #expect(ModelDump.text(copy) == ModelDump.text(database))
    }

    @Test("Bin on: an entry, and a group with what it holds, go to the bin, counted; nothing is logged; Restore puts them back")
    func toBin() throws {
        var fixture = Fixture()
        // A holds the entry a1 and B, which holds b1.
        for (target, object, count, home) in [
            (Self.entryTarget(fixture.tree.entryB), DatabaseObject.entry(fixture.tree.entryB), (1, 0), fixture.tree.groupB),
            (Self.groupTarget(fixture.tree.groupA), .group(fixture.tree.groupA), (2, 1), fixture.tree.root)
        ] {
            let plan = Deletion(outcome: .recycled, isInBin: false, entries: count.0, groups: count.1)
            #expect(try fixture.tree.database.deletion(of: target) == plan)
            #expect(try fixture.tree.database.delete(target, recycleBinName: "New", now: Self.now) == plan)
            #expect(fixture.tree.database.parent(of: object) == fixture.bin, "the bin that is there, not a new one")
            #expect(fixture.tree.database.deletedObjects.isEmpty)
            #expect(try fixture.tree.database.restore(object, now: Self.now) == RestoredPlace(group: home, fallback: nil))
        }
    }

    @Test("No bin yet: one is made, under the top group, with the name given")
    func binIsMade() throws {
        var tree = Base.tree()
        #expect(try tree.database.delete(Self.entryTarget(tree.entryA), recycleBinName: "Corbeille", now: Self.now).outcome == .recycled)
        let bin = try #require(tree.database.recycleBinGroup)
        #expect(tree.database.group(bin)?.name == "Corbeille")
        #expect(tree.database.parent(of: .group(bin)) == tree.root)
        #expect(tree.database.parent(of: .entry(tree.entryA)) == bin)
    }

    @Test("Bin off, or in the bin at any depth: for good, and which of the two is said")
    func forGood() throws {
        var off = Fixture(binIsOff: true)
        let plan = Deletion(outcome: .deleted, isInBin: false, entries: 2, groups: 1)
        #expect(try off.tree.database.deletion(of: Self.groupTarget(off.tree.groupA)) == plan)
        #expect(try off.tree.database.delete(Self.groupTarget(off.tree.groupA), recycleBinName: "New", now: Self.now) == plan)
        #expect(off.tree.database.firstEntry(off.tree.entryB) == nil)
        #expect(off.tree.database.deletedObjects.map(\.uuid)
            == [off.tree.groupA, off.tree.entryA, off.tree.groupB, off.tree.entryB])

        var fixture = Fixture()
        for target in [Self.entryTarget(fixture.oldEntry), Self.entryTarget(fixture.gone)] {
            let plan = Deletion(outcome: .deleted, isInBin: true, entries: 1, groups: 0)
            #expect(try fixture.tree.database.deletion(of: target) == plan)
            #expect(try fixture.tree.database.delete(target, recycleBinName: "New", now: Self.now) == plan)
        }
        #expect(try fixture.tree.database.delete(Self.groupTarget(fixture.old), recycleBinName: "New", now: Self.now)
            == Deletion(outcome: .deleted, isInBin: true, entries: 0, groups: 0), "an empty group")
        #expect(fixture.tree.database.deletedObjects.map(\.uuid) == [fixture.oldEntry, fixture.gone, fixture.old])
    }

    @Test("Emptying the bin counts and removes what it holds, bin on or off; the bin stays, the rest too", arguments: [false, true])
    func emptyBin(binIsOff: Bool) throws {
        var fixture = Fixture(binIsOff: binIsOff)
        let plan = Deletion(outcome: .deleted, isInBin: true, entries: 2, groups: 1)
        #expect(try fixture.tree.database.deletion(of: .binContents) == plan)
        #expect(try fixture.tree.database.delete(.binContents, recycleBinName: "New", now: Self.now) == plan)
        let bin = try #require(fixture.tree.database.group(fixture.bin))
        #expect(bin.groups.isEmpty && bin.entries.isEmpty)
        #expect(fixture.tree.database.entry(fixture.tree.entryB) != nil)
        #expect(try fixture.tree.database.deletion(of: .binContents)
            == Deletion(outcome: .deleted, isInBin: true, entries: 0, groups: 0))
    }

    @Test("The top group, the bin, a group that holds the bin, and what is not there: never deleted, bin on or off",
          arguments: [false, true])
    func refusals(binIsOff: Bool) throws {
        var fixture = Fixture(binIsOff: binIsOff)
        try fixture.tree.database.move(.group(fixture.tree.groupB), to: fixture.tree.root, now: Self.now)
        try fixture.tree.database.moveGroup(fixture.bin, to: fixture.tree.groupA, now: Self.now)
        let database = fixture.tree.database
        Self.refused(database, Self.groupTarget(fixture.tree.root), .topGroup)
        Self.refused(database, Self.groupTarget(fixture.bin), .recycleBin)
        Self.refused(database, Self.groupTarget(fixture.tree.groupA), .holdsRecycleBin)
        Self.refused(database, Self.groupTarget(UUID()), .missing)
        Self.refused(database, Self.entryTarget(UUID()), .missing)
        Self.refused(database, Self.entryTarget(fixture.tree.groupB), .missing)
        Self.refused(Base.tree().database, .binContents, .missing)
    }

    @Test("A root named as the bin is no bin: there is nothing to empty (KDBX-NOTES G24)")
    func rootAsBin() {
        var tree = Base.tree()
        tree.database.meta.recycleBinUUID = tree.root
        Self.refused(tree.database, .binContents, .missing)
    }

    @Test("An object whose UUID repeats, or that is below a group whose UUID repeats, is not deleted")
    func repeated() {
        var fixture = Fixture()
        var twin = Group(uuid: fixture.tree.groupB, name: "B twin")
        let below = Base.entry("below the copy the index skips")
        twin.entries = [below]
        fixture.tree.database.root.groups.append(twin)
        fixture.tree.database.root.entries.append(Base.entry("a1 again", uuid: fixture.tree.entryA))
        for target in [Self.groupTarget(fixture.tree.groupB), Self.entryTarget(fixture.tree.entryB), Self.entryTarget(below.uuid),
                       Self.entryTarget(fixture.tree.entryA)] {
            Self.refused(fixture.tree.database, target, .repeatedUUID)
        }
    }

    @Test("What holds an object whose UUID repeats goes to the bin, and comes back; it does not go for good, nor with the bin")
    func repeatedInside() throws {
        var fixture = Fixture()
        fixture.tree.database.root.entries.append(Base.entry("b1 again", uuid: fixture.tree.entryB))
        #expect(try fixture.tree.database.delete(Self.groupTarget(fixture.tree.groupA), recycleBinName: "New", now: Self.now).outcome
            == .recycled)
        Self.refused(fixture.tree.database, Self.groupTarget(fixture.tree.groupA), .repeatedUUIDInside)
        Self.refused(fixture.tree.database, .binContents, .repeatedUUIDInside)
        try fixture.tree.database.restore(.group(fixture.tree.groupA), now: Self.now)
        #expect(fixture.tree.database.parent(of: .group(fixture.tree.groupB)) == fixture.tree.groupA)
        fixture.tree.database.meta.recycleBinEnabled = false
        Self.refused(fixture.tree.database, Self.groupTarget(fixture.tree.groupA), .repeatedUUIDInside)
        // An empty group too, not only an entry.
        var groups = Fixture(binIsOff: true)
        let twin = Group(name: "Twin")
        groups.tree.database.root.groups[0].groups.append(twin)
        groups.tree.database.root.groups.append(twin)
        Self.refused(groups.tree.database, Self.groupTarget(groups.tree.groupA), .repeatedUUIDInside)
    }

    @Test("Another group has the bin's UUID: nothing goes there, since it could not come back, and it is not emptied")
    func repeatedBin() throws {
        var fixture = Fixture()
        fixture.tree.database.root.groups.append(Group(uuid: fixture.bin, name: "Bin twin"))
        Self.refused(fixture.tree.database, Self.entryTarget(fixture.tree.entryA), .repeatedBin)
        Self.refused(fixture.tree.database, .binContents, .repeatedBin)
        fixture.tree.database.meta.recycleBinEnabled = false
        #expect(try fixture.tree.database.deletion(of: Self.entryTarget(fixture.tree.entryA)).outcome == .deleted, "the bin takes no part")
    }

    @Test("A UUID that another object still has is not logged as deleted: a merge could delete that one (KDBX-NOTES G27)")
    func liveUUIDNotLogged() throws {
        var fixture = Fixture(binIsOff: true)
        // The UUID of the root's entry, for a group in A: each is one of its kind, so each can be deleted.
        fixture.tree.database.root.groups[0].groups.append(Group(uuid: fixture.tree.rootEntry, name: "S"))
        try fixture.tree.database.delete(Self.groupTarget(fixture.tree.rootEntry), recycleBinName: "New", now: Self.now)
        #expect(fixture.tree.database.entry(fixture.tree.rootEntry) != nil)
        #expect(fixture.tree.database.deletedObjects.isEmpty)
        try fixture.tree.database.delete(Self.entryTarget(fixture.tree.rootEntry), recycleBinName: "New", now: Self.now)
        #expect(fixture.tree.database.deletedObjects.map(\.uuid) == [fixture.tree.rootEntry])
    }

    @Test("A tree as deep as a file can be, on a 512 KiB stack (Apple secondary threads): counted without recursion")
    func deepTree() throws {
        let depth = 4_096
        let box: DeepBox = {
            var chain = Group(name: "deepest")
            for _ in 2..<depth {
                var parent = Group(name: "")
                parent.groups = [chain]
                chain = parent
            }
            var database = Base.tree().database
            database.meta.recycleBinEnabled = false
            database.root.groups = [chain]
            return DeepBox(database)
        }()
        let plan = try KDBXSaveTests.onSmallStack { () -> Deletion? in
            let top = box.database.root.groups[0].uuid
            let plan = try? box.database.deletion(of: .object(.group(top)))
            _ = try? box.database.delete(.object(.group(top)), recycleBinName: "", now: Self.now)
            return plan
        }
        #expect(plan?.groups == depth - 2)
        #expect(box.database.root.groups.isEmpty)
        #expect(box.database.deletedObjects.count == depth - 1)
    }
}
