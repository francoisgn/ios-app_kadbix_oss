// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import KDBXKit

/// #213: where an object is, where it can go, and what a move or a restore did, for the app's screens.
@Suite("Places: move and restore")
struct DatabasePlacesTests {
    typealias Base = DatabaseEditTests
    static let now = Base.now

    /// `DatabaseEditTests.tree` and a bin holding the group "Old" (entry "o1") and the entry "gone".
    struct Fixture {
        var tree: Base.Tree
        let bin = UUID(), old = UUID(), oldEntry = UUID(), gone = UUID()

        init(binIsOff: Bool = false) {
            tree = Base.tree()
            var oldGroup = Group(uuid: old, name: "Old")
            oldGroup.entries = [Base.entry("o1", uuid: oldEntry)]
            var binGroup = Group(uuid: bin, name: "Bin")
            binGroup.groups = [oldGroup]
            binGroup.entries = [Base.entry("gone", uuid: gone)]
            tree.database.root.groups.append(binGroup)
            tree.database.meta.recycleBinUUID = bin
            // Absent counts as on (KDBX-NOTES G23).
            tree.database.meta.recycleBinEnabled = binIsOff ? false : nil
        }
    }

    @Test("What is in the bin can be restored, at any depth, bin on or off; the bin, the root and the rest cannot",
          arguments: [false, true])
    func restorable(binIsOff: Bool) {
        let fixture = Fixture(binIsOff: binIsOff)
        let database = fixture.tree.database
        #expect(database.recycleBinGroup == fixture.bin)
        for object in [DatabaseObject.entry(fixture.gone), .group(fixture.old), .entry(fixture.oldEntry)] {
            #expect(database.canRestore(object))
        }
        for object in [DatabaseObject.group(fixture.bin), .group(fixture.tree.root), .group(fixture.tree.groupB),
                       .entry(fixture.tree.entryB), .entry(UUID()), .entry(fixture.old)] {
            #expect(!database.canRestore(object))
        }
        #expect(database.isInRecycleBin(group: fixture.bin))
        #expect(database.isInRecycleBin(group: fixture.old))
        #expect(!database.isInRecycleBin(group: fixture.tree.root))
        #expect(!database.isInRecycleBin(group: UUID()))
    }

    @Test("A root named as the bin is no bin: nothing in the vault is taken for deleted")
    func rootAsBin() {
        var tree = Base.tree()
        tree.database.meta.recycleBinUUID = tree.root
        #expect(tree.database.recycleBinGroup == nil)
        #expect(!tree.database.canRestore(.entry(tree.rootEntry)))
        #expect(tree.database.moveDestinations(for: nil).count == 3)
    }

    @Test("The parent, by kind: a group and an entry with one UUID are two objects (#195)")
    func parentByKind() {
        var tree = Base.tree()
        tree.database.root.entries.append(Base.entry("twin", uuid: tree.groupB))
        #expect(tree.database.parent(of: .group(tree.groupB)) == tree.groupA)
        #expect(tree.database.parent(of: .entry(tree.groupB)) == tree.root)
        #expect(tree.database.parent(of: .group(tree.root)) == nil)
        #expect(tree.database.parent(of: .entry(UUID())) == nil)
    }

    @Test("The top group, the recycle bin and an object that is not there cannot move, wherever to")
    func unmovable() throws {
        let fixture = Fixture()
        let database = fixture.tree.database
        let missing = UUID()
        #expect(throws: DatabaseEditError.rootGroup) { try database.checkMovable(.group(fixture.tree.root)) }
        #expect(throws: DatabaseEditError.recycleBin) { try database.checkMovable(.group(fixture.bin)) }
        #expect(throws: DatabaseEditError.unknownGroup(missing)) { try database.checkMovable(.group(missing)) }
        #expect(throws: DatabaseEditError.unknownEntry(missing)) { try database.checkMovable(.entry(missing)) }
        try database.checkMovable(.group(fixture.tree.groupA))
        try database.checkMovable(.entry(fixture.gone))
        var copy = database
        #expect(throws: DatabaseEditError.recycleBin) {
            try copy.move(.group(fixture.bin), to: fixture.tree.groupA, now: Self.now)
        }
        #expect(ModelDump.text(copy) == ModelDump.text(database))
    }

    @Test("Destinations of a group: every group but the bin, in document order; itself, what it holds and its parent refused")
    func destinationsOfGroup() {
        var fixture = Fixture()
        fixture.tree.database.root.groups.append(Group(name: "Z"))
        let list = fixture.tree.database.moveDestinations(for: .group(fixture.tree.groupA))
        #expect(list.map(\.name) == ["Root", "A", "B", "Z"])
        #expect(list.map(\.depth) == [0, 1, 2, 1])
        #expect(list.map(\.parentName) == [nil, "Root", "A", "Root"])
        #expect(list.map(\.refusal) == [.current, .itself, .insideItself, nil])
        #expect(list.map(\.id) == [0, 1, 2, 3])
    }

    @Test("Destinations of an entry: its own group refused; of an entry in the bin, and of a new entry: all of them")
    func destinationsOfEntry() {
        let fixture = Fixture()
        let database = fixture.tree.database
        #expect(database.moveDestinations(for: .entry(fixture.tree.entryA)).map(\.refusal) == [nil, .current, nil])
        #expect(database.moveDestinations(for: .entry(fixture.gone)).map(\.refusal) == [nil, nil, nil])
        #expect(database.moveDestinations(for: nil).map(\.refusal) == [nil, nil, nil])
    }

    @Test("A group whose UUID repeats, and what is below it, cannot be chosen: the object could land in the other one")
    func destinationsRepeated() {
        var tree = Base.tree()
        tree.database.root.groups.append(Group(uuid: tree.groupA, name: "A again"))
        let list = tree.database.moveDestinations(for: .entry(tree.rootEntry))
        #expect(list.map(\.name) == ["Root", "A", "B", "A again"])
        #expect(list.map(\.refusal) == [.current, .repeatedUUID, .repeatedUUID, .repeatedUUID])
        #expect(Set(list.map(\.id)).count == 4)
    }

    @Test("Moving says whether something moved; to the current group nothing changes")
    func moveSaysWhetherItMoved() throws {
        var tree = Base.tree()
        let before = ModelDump.text(tree.database)
        #expect(try !tree.database.move(.entry(tree.entryA), to: tree.groupA, now: Self.now))
        #expect(try !tree.database.move(.group(tree.groupB), to: tree.groupA, now: Self.now))
        #expect(ModelDump.text(tree.database) == before)
        #expect(try tree.database.move(.entry(tree.entryA), to: tree.root, now: Self.now))
        #expect(try tree.database.move(.group(tree.groupB), to: tree.root, now: Self.now))
        #expect(tree.database.parent(of: .entry(tree.entryA)) == tree.root)
        #expect(tree.database.parent(of: .group(tree.groupB)) == tree.root)
        #expect(tree.database.entry(tree.entryA)?.previousParentGroup == tree.groupA)
    }

    @Test("The engine's refusals come through: into itself, into what it holds, a group that is gone")
    func moveRefusals() {
        var tree = Base.tree()
        let gone = UUID()
        for target in [tree.groupA, tree.groupB] {
            #expect(throws: DatabaseEditError.intoOwnSubtree(tree.groupA)) {
                try tree.database.move(.group(tree.groupA), to: target, now: Self.now)
            }
        }
        #expect(throws: DatabaseEditError.unknownGroup(gone)) {
            try tree.database.move(.entry(tree.entryA), to: gone, now: Self.now)
        }
    }

    @Test("The bin, a group in it, a group whose UUID repeats or below one take nothing by a move, whoever calls it (#300, point 8)")
    func moveChecksDestination() throws {
        var fixture = Fixture()
        var twin = Group(uuid: fixture.tree.groupB, name: "B twin")
        let below = Group(name: "Below the twin")
        twin.groups = [below]
        fixture.tree.database.root.groups.append(twin)
        let before = ModelDump.text(fixture.tree.database)
        let object = DatabaseObject.entry(fixture.tree.rootEntry)
        for (target, problem) in [(fixture.bin, DestinationProblem.inRecycleBin), (fixture.old, .inRecycleBin),
                                  (fixture.tree.groupB, .repeatedUUID), (below.uuid, .repeatedUUID)] {
            #expect(throws: DatabaseEditError.destination(target, problem)) {
                try fixture.tree.database.move(object, to: target, now: Self.now)
            }
        }
        #expect(try !fixture.tree.database.move(.entry(fixture.gone), to: fixture.bin, now: Self.now), "there already: nothing to refuse")
        #expect(ModelDump.text(fixture.tree.database) == before)
    }

    @Test("Restoring says where it went: the group it was deleted from, also when that is the root")
    func restoreToPrevious() throws {
        var tree = Base.tree()
        for (object, home) in [(DatabaseObject.entry(tree.entryB), tree.groupB), (.group(tree.groupA), tree.root)] {
            switch object {
            case .entry(let uuid): try tree.database.deleteEntry(uuid, recycleBinName: "Bin", now: Self.now)
            case .group(let uuid): try tree.database.deleteGroup(uuid, recycleBinName: "Bin", now: Self.now)
            }
            #expect(tree.database.canRestore(object))
            #expect(try tree.database.restore(object, now: Base.later) == RestoredPlace(group: home, fallback: nil))
            #expect(tree.database.parent(of: object) == home)
        }
    }

    @Test("Its group is in the bin too, is gone, or was never recorded: the object goes to the root, and it is said")
    func restoreToRoot() throws {
        var fixture = Fixture()
        let toRoot = RestoredPlace(group: fixture.tree.root, fallback: .missing)
        #expect(try fixture.tree.database.restore(.entry(fixture.gone), now: Self.now) == toRoot, "never recorded")
        #expect(try fixture.tree.database.restore(.entry(fixture.oldEntry), now: Self.now) == toRoot, "never recorded")
        try fixture.tree.database.deleteEntry(fixture.tree.entryB, recycleBinName: "Bin", now: Self.now)
        try fixture.tree.database.deleteGroup(fixture.tree.groupB, recycleBinName: "Bin", now: Self.now)
        #expect(try fixture.tree.database.restore(.entry(fixture.tree.entryB), now: Self.now)
                == RestoredPlace(group: fixture.tree.root, fallback: .inRecycleBin))
        try fixture.tree.database.deleteEntry(fixture.tree.entryA, recycleBinName: "Bin", now: Self.now)
        let groupA = fixture.tree.groupA
        fixture.tree.database.root.groups.removeAll { $0.uuid == groupA }
        #expect(try fixture.tree.database.restore(.entry(fixture.tree.entryA), now: Self.now) == toRoot, "gone")
        #expect(throws: DatabaseEditError.notInRecycleBin(fixture.tree.rootEntry)) {
            try fixture.tree.database.restore(.entry(fixture.tree.rootEntry), now: Self.now)
        }
    }

    @Test("One rule for a destination, moved to or restored to: a missing group, the bin and a repeated UUID cannot take anything")
    func destinationRule() {
        var fixture = Fixture()
        var twin = Group(uuid: fixture.tree.groupB, name: "B twin")
        let below = Group(name: "Below the twin")
        twin.groups = [below]
        fixture.tree.database.root.groups.append(twin)
        let database = fixture.tree.database
        #expect(database.destinationProblem(fixture.tree.root) == nil)
        #expect(database.destinationProblem(fixture.tree.groupA) == nil)
        #expect(database.destinationProblem(nil) == .missing)
        #expect(database.destinationProblem(UUID()) == .missing)
        #expect(database.destinationProblem(fixture.bin) == .inRecycleBin)
        #expect(database.destinationProblem(fixture.old) == .inRecycleBin)
        #expect(database.destinationProblem(fixture.tree.groupB) == .repeatedUUID)
        #expect(database.destinationProblem(below.uuid) == .repeatedUUID, "also below the copy the index skips")
    }

    @Test("Its group's UUID repeats, or a group above it: restored to the root, still editable and movable (review of #298)",
          arguments: [false, true])
    func restoreBesideRepeated(isBelow: Bool) throws {
        var fixture = Fixture()
        var twin = Group(uuid: fixture.tree.groupB, name: "B twin")
        let below = Group(name: "Below the twin")
        twin.groups = [below]
        fixture.tree.database.root.groups.append(twin)
        var entry = Base.entry("from a repeated group")
        entry.previousParentGroup = isBelow ? below.uuid : fixture.tree.groupB
        var group = Group(name: "too")
        group.previousParentGroup = entry.previousParentGroup
        fixture.tree.database.root.groups[1].entries.append(entry)
        fixture.tree.database.root.groups[1].groups.append(group)
        for object in [DatabaseObject.entry(entry.uuid), .group(group.uuid)] {
            #expect(try fixture.tree.database.restore(object, now: Self.now)
                == RestoredPlace(group: fixture.tree.root, fallback: .repeatedUUID))
            #expect(fixture.tree.database.parent(of: object) == fixture.tree.root)
            #expect(!fixture.tree.database.uneditableUUIDs.contains(object.uuid))
        }
    }

    @Test("Not in the bin: not restored, even when the group it was in before shares its UUID (#300, point 2)")
    func notInBinBesideRepeated() throws {
        var fixture = Fixture()
        fixture.tree.database.root.groups.append(Group(uuid: fixture.tree.groupB, name: "B twin"))
        // In A, so that a move to the root would show.
        fixture.tree.database.root.groups[0].entries[0].previousParentGroup = fixture.tree.groupB
        let before = ModelDump.text(fixture.tree.database)
        #expect(throws: DatabaseEditError.notInRecycleBin(fixture.tree.entryA)) {
            try fixture.tree.database.restore(.entry(fixture.tree.entryA), now: Self.now)
        }
        #expect(ModelDump.text(fixture.tree.database) == before)
    }

    @Test("The group it was in before has the UUID of two entries, and is not in the tree: missing, not repeated (#300, point 4)")
    func previousGroupNamedAsRepeatedEntry() throws {
        var fixture = Fixture()
        let shared = UUID()
        fixture.tree.database.root.entries += [Base.entry("one", uuid: shared), Base.entry("two", uuid: shared)]
        #expect(fixture.tree.database.destinationProblem(shared) == .missing)
        fixture.tree.database.root.groups[1].entries[0].previousParentGroup = shared
        #expect(try fixture.tree.database.restore(.entry(fixture.gone), now: Self.now)
            == RestoredPlace(group: fixture.tree.root, fallback: .missing))
    }

}

extension DatabasePlacesTests {
    @Test("The root's UUID repeats: no place is left, the object stays in the bin")
    func restoreWithRepeatedRoot() throws {
        var fixture = Fixture()
        fixture.tree.database.root.groups.append(Group(uuid: fixture.tree.root, name: "Root twin"))
        let before = ModelDump.text(fixture.tree.database)
        #expect(throws: DatabaseEditError.uuidInUse(fixture.tree.root)) {
            try fixture.tree.database.restore(.entry(fixture.gone), now: Self.now)
        }
        #expect(ModelDump.text(fixture.tree.database) == before)
    }

    @Test("A group two levels below the moved one is inside it too")
    func destinationsDeepInside() throws {
        var tree = Base.tree()
        let deep = Group(name: "C")
        try tree.database.add(deep, to: tree.groupB, now: Self.now)
        let list = tree.database.moveDestinations(for: .group(tree.groupA))
        #expect(list.map(\.name) == ["Root", "A", "B", "C"])
        #expect(list.map(\.refusal) == [.current, .itself, .insideItself, .insideItself])
    }

    @Test("A new entry refused by the bin goes to the group chosen next, with what was typed; an existing one stays")
    func draftToAnotherGroup() throws {
        var fixture = Fixture()
        var draft = EntryDraft(newEntryIn: fixture.old, of: fixture.tree.database)
        draft.title.text = "typed"
        #expect(throws: EntryDraftError.inRecycleBin(fixture.old)) { try draft.apply(to: &fixture.tree.database, now: Self.now) }
        draft.setGroup(fixture.tree.groupB)
        #expect(try draft.apply(to: &fixture.tree.database, now: Self.now))
        guard case .new(let parent, let uuid) = draft.target else { Issue.record("not a new entry"); return }
        #expect(parent == fixture.tree.groupB)
        #expect(fixture.tree.database.parent(of: .entry(uuid)) == fixture.tree.groupB)
        #expect(Base.title(fixture.tree.database.entry(uuid)) == "typed")
        var existing = try #require(EntryDraft(editing: fixture.tree.entryA, in: fixture.tree.database))
        existing.setGroup(fixture.tree.root)
        #expect(existing.target == .existing(fixture.tree.entryA))
    }

    @Test("A tree as deep as a file can be, on a 512 KiB stack (Apple secondary threads): no recursion")
    func deepTree() throws {
        let depth = 4_096
        let box: DeepBox = {
            var chain = Group(name: "deepest")
            for _ in 1..<depth {
                var parent = Group(name: "")
                parent.groups = [chain]
                chain = parent
            }
            var database = Base.tree().database
            database.root = chain
            return DeepBox(database)
        }()
        let last = try KDBXSaveTests.onSmallStack { () -> MoveDestination? in
            let last = box.database.moveDestinations(for: nil).last
            // Freed one level at a time: the release of a deep value is recursive.
            while let next = box.database.root.groups.popLast() { box.database.root = next }
            return last
        }
        #expect(last?.name == "deepest")
        #expect(last?.depth == depth - 1)
    }
}
