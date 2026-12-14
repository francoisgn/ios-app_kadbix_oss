// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit
import Testing

/// LOT-014 part 2: tags, custom icons, attachments (docs/lots/LOT-014-model-edits.md).
@Suite("Model edits: tags, icons, attachments")
struct DatabaseEditAssetTests {
    static let now = DatabaseEditTests.now
    static let later = DatabaseEditTests.later

    static func withPool(_ contents: [[UInt8]], meta: Meta = Meta()) -> DatabaseEditTests.Tree {
        var tree = DatabaseEditTests.tree(meta: meta)
        tree.database.binaries = contents.map { InnerBinary(flags: 0, content: $0) }
        return tree
    }

    static func attach(_ tree: inout DatabaseEditTests.Tree, _ entry: UUID, _ refs: [Int]) throws {
        var edited = try #require(tree.database.entry(entry))
        edited.binaries = refs.enumerated().map { EntryBinary(key: "f\($0.offset)", ref: $0.element) }
        tree.database.replaceForTest(edited)
    }

    static func contents(_ database: Database, _ entry: UUID) -> [[UInt8]] {
        (database.entry(entry)?.binaries ?? []).map { database.binary($0)?.content ?? [] }
    }

    // MARK: Tags

    @Test("Setting tagList stores the tags ';'-separated, trimmed, without empty items or duplicates (XSD)")
    func tags() {
        var entry = DatabaseEditTests.entry("t")
        entry.tagList = [" work ", "", "bank", "work"]
        #expect(entry.tags == "work;bank")
        #expect(entry.tagList == ["work", "bank"])
        var group = Group(name: "g")
        group.tagList = ["a;b", "c,d"]
        #expect(group.tagList == ["a", "b", "c", "d"])
        #expect(group.tags == "a;b;c;d")
    }

    // MARK: Custom icons

    @Test("A custom icon is added once per content; its time is set only in a 4.1 vault (G8)")
    func addIcon() {
        var tree = DatabaseEditTests.tree()
        let first = tree.database.addCustomIcon([1, 2, 3], now: Self.now)
        let again = tree.database.addCustomIcon([1, 2, 3], now: Self.later)
        let other = tree.database.addCustomIcon([4], now: Self.now)
        #expect(first == again && first != other)
        #expect(tree.database.meta.customIcons.map(\.uuid) == [first, other])
        #expect(tree.database.meta.customIcons.allSatisfy { $0.lastModificationTime == nil && $0.name == nil })
        #expect(!tree.database.usesKDBX41Features)

        tree.database.formatVersion = .init(major: 4, minor: 1)
        let timed = tree.database.addCustomIcon([5], now: Self.now)
        #expect(tree.database.meta.customIcons.last?.uuid == timed)
        #expect(tree.database.meta.customIcons.last?.lastModificationTime == Self.now)
    }

    @Test("Removing unused custom icons keeps those an entry, a history item or a group uses, and logs the others")
    func removeUnusedIcons() throws {
        var tree = DatabaseEditTests.tree()
        let byEntry = tree.database.addCustomIcon([1], now: Self.now)
        let byHistory = tree.database.addCustomIcon([2], now: Self.now)
        let byGroup = tree.database.addCustomIcon([3], now: Self.now)
        let unused = tree.database.addCustomIcon([4], now: Self.now)

        var entry = try #require(tree.database.entry(tree.entryA))
        entry.customIconUUID = byHistory
        tree.database.replaceForTest(entry)
        entry.customIconUUID = byEntry
        try tree.database.update(entry, now: Self.now)
        var group = try #require(tree.database.group(tree.groupB))
        group.customIconUUID = byGroup
        try tree.database.update(group, now: Self.now)

        #expect(tree.database.removeUnusedCustomIcons(now: Self.later) == [unused])
        #expect(tree.database.meta.customIcons.map(\.uuid) == [byEntry, byHistory, byGroup])
        #expect(tree.database.deletedObjects.map(\.uuid) == [unused])
        #expect(tree.database.deletedObjects.first?.deletionTime == Self.later)
    }

    // MARK: Attachments

    @Test("An attachment's content goes into the pool once per content and flag (G6)")
    func attachmentReference() {
        var tree = Self.withPool([[9, 9]])
        let first = tree.database.attachmentReference([1, 2], protectInMemory: false)
        let same = tree.database.attachmentReference([1, 2], protectInMemory: false)
        let existing = tree.database.attachmentReference([9, 9], protectInMemory: false)
        let protected = tree.database.attachmentReference([1, 2], protectInMemory: true)
        #expect(first == 1 && same == 1 && existing == 0 && protected == 2)
        #expect(tree.database.binaries.map(\.protectInMemory) == [false, false, true])
    }

    @Test("A binary an edit leaves unreferenced is dropped and references are renumbered; one unreferenced on read stays (G6)")
    func dropOrphans() throws {
        // Pool: 0 unreferenced on read, 1 used by entry A only, 2 used by A and B, 3 used by B.
        var meta = Meta()
        meta.historyMaxItems = 0
        meta.recycleBinEnabled = false
        var tree = Self.withPool([[0], [1], [2], [3]], meta: meta)
        try Self.attach(&tree, tree.entryA, [1, 2])
        try Self.attach(&tree, tree.entryB, [2, 3])

        var edited = try #require(tree.database.entry(tree.entryA))
        edited.binaries = [EntryBinary(key: "f1", ref: 2)]
        try tree.database.update(edited, now: Self.now)
        #expect(tree.database.binaries.map(\.content) == [[0], [2], [3]])
        #expect(Self.contents(tree.database, tree.entryA) == [[2]])
        #expect(Self.contents(tree.database, tree.entryB) == [[2], [3]])

        _ = try tree.database.deleteEntry(tree.entryB, recycleBinName: "Bin", now: Self.now)
        #expect(tree.database.binaries.map(\.content) == [[0], [2]])
        #expect(Self.contents(tree.database, tree.entryA) == [[2]])
    }

    @Test("A binary still used by a history item is kept until that item goes")
    func historyKeepsBinary() throws {
        var tree = Self.withPool([[1]])
        try Self.attach(&tree, tree.entryA, [0])
        var edited = try #require(tree.database.entry(tree.entryA))
        edited.binaries = []
        try tree.database.update(edited, now: Self.now)
        #expect(tree.database.binaries.count == 1)
        #expect(tree.database.entry(tree.entryA)?.history.first?.binaries.first?.ref == 0)

        try tree.database.removeHistory(of: tree.entryA, at: [0])
        #expect(tree.database.binaries.isEmpty)
    }

    @Test("References in history items are renumbered too")
    func historyRenumbered() throws {
        var meta = Meta()
        meta.recycleBinEnabled = false
        var tree = Self.withPool([[1], [2]], meta: meta)
        try Self.attach(&tree, tree.entryB, [0])
        try Self.attach(&tree, tree.entryA, [1])
        var edited = try #require(tree.database.entry(tree.entryA))
        edited.binaries = []
        try tree.database.update(edited, now: Self.now)
        _ = try tree.database.deleteEntry(tree.entryB, recycleBinName: "Bin", now: Self.now)
        let item = try #require(tree.database.entry(tree.entryA)?.history.first)
        #expect(tree.database.binaries.map(\.content) == [[2]])
        #expect(item.binaries.first.flatMap(tree.database.binary)?.content == [2])
    }

    @Test("Emptying the bin drops the binaries only its objects used")
    func emptyBinDropsBinaries() throws {
        var tree = Self.withPool([[1], [2]])
        try Self.attach(&tree, tree.entryA, [0])
        try Self.attach(&tree, tree.entryB, [1])
        _ = try tree.database.deleteGroup(tree.groupB, recycleBinName: "Bin", now: Self.now)
        #expect(tree.database.binaries.count == 2)
        tree.database.emptyRecycleBin(now: Self.later)
        #expect(tree.database.binaries.map(\.content) == [[1]])
        #expect(Self.contents(tree.database, tree.entryA) == [[1]])
    }

    @Test("Attachments, tags and icons survive a save and a reopen")
    func roundTrip() throws {
        var tree = DatabaseEditTests.tree()
        tree.database.saveSettings = try KDBXSaveTests.settings()
        let icon = tree.database.addCustomIcon([0x89, 0x50, 0x4E, 0x47], now: Self.now)
        var edited = try #require(tree.database.entry(tree.entryA))
        edited.binaries = [EntryBinary(key: "id.p12", ref: tree.database.attachmentReference([7, 7, 7], protectInMemory: true))]
        edited.tagList = ["bank"]
        edited.customIconUUID = icon
        try tree.database.update(edited, now: Self.now)

        let key = try KDBXSaveTests.key()
        let reopened = try KDBXDatabase.open(Data(try KDBXDatabase.save(tree.database, key: key)), key: key)
        let entry = try #require(reopened.entry(tree.entryA))
        #expect(entry.tagList == ["bank"])
        #expect(entry.customIconUUID == icon)
        #expect(entry.binaries.map(\.key) == ["id.p12"])
        #expect(entry.binaries.first.flatMap(reopened.binary)?.content == [7, 7, 7])
        #expect(reopened.meta.customIcons.map(\.data) == [[0x89, 0x50, 0x4E, 0x47]])
        #expect(reopened.formatVersion == .init(major: 4, minor: 0))
    }
}
