// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit
import Testing

/// LOT-014 part 2: tags, custom icons, attachments (docs/lots/LOT-014-model-edits.md); the pool: `DatabaseEditPoolTests`.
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

    /// The contents an entry's references name (empty for a dangling one).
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

    @Test("Removing unused custom icons keeps those an entry, a history item or a group uses; a 4.0 vault logs none")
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
        // A 4.0 vault: logging a deleted icon is 4.1 (docs/specs/README.md §3), so nothing is logged.
        #expect(tree.database.deletedObjects.isEmpty)
    }

    @Test("Removed icons come back and are logged in Meta/CustomIcons order; logged only in a 4.1 vault (S3)")
    func removedIconsOrder() throws {
        var tree = DatabaseEditTests.tree()
        tree.database.formatVersion = .init(major: 4, minor: 1)
        let first = tree.database.addCustomIcon([1], now: Self.now)
        let used = tree.database.addCustomIcon([2], now: Self.now)
        let second = tree.database.addCustomIcon([3], now: Self.now)
        var group = try #require(tree.database.group(tree.groupA))
        group.customIconUUID = used
        try tree.database.update(group, now: Self.now)

        #expect(tree.database.removeUnusedCustomIcons(now: Self.later) == [first, second])
        #expect(tree.database.meta.customIcons.map(\.uuid) == [used])
        #expect(tree.database.deletedObjects.map(\.uuid) == [first, second])
        #expect(tree.database.deletedObjects.allSatisfy { $0.deletionTime == Self.later })
    }

    @Test("An unused icon whose UUID Meta/CustomIcons holds twice is returned and logged once, in first-seen order (#196)")
    func duplicatedUnusedIcon() throws {
        var tree = DatabaseEditTests.tree()
        tree.database.formatVersion = .init(major: 4, minor: 1)
        // A malformed file: one UUID twice in Meta/CustomIcons, around a used icon and another unused one.
        let duplicated = UUID(), used = UUID(), other = UUID()
        tree.database.meta.customIcons = [duplicated, used, other, duplicated].enumerated().map {
            CustomIcon(uuid: $0.element, data: [UInt8($0.offset)])
        }
        var group = try #require(tree.database.group(tree.groupA))
        group.customIconUUID = used
        try tree.database.update(group, now: Self.now)

        #expect(tree.database.removeUnusedCustomIcons(now: Self.later) == [duplicated, other])
        #expect(tree.database.meta.customIcons.map(\.uuid) == [used])
        #expect(tree.database.deletedObjects.map(\.uuid) == [duplicated, other])
    }

    @Test("An icon used only by a second sibling group's entry or by a nested history item is kept")
    func iconWalks() throws {
        var tree = DatabaseEditTests.tree()
        let bySibling = tree.database.addCustomIcon([1], now: Self.now)
        let byNested = tree.database.addCustomIcon([2], now: Self.now)
        let unused = tree.database.addCustomIcon([3], now: Self.now)
        let groupC = Group(name: "C")
        try tree.database.add(groupC, to: tree.root, now: Self.now)
        var entryC = DatabaseEditTests.entry("c1")
        entryC.customIconUUID = bySibling
        try tree.database.add(entryC, to: groupC.uuid, now: Self.now)
        var entry = try #require(tree.database.entry(tree.entryA))
        var nested = entry
        nested.customIconUUID = byNested
        var outer = entry
        outer.history = [nested]
        entry.history = [outer]
        tree.database.replaceForTest(entry)

        #expect(tree.database.removeUnusedCustomIcons(now: Self.later) == [unused])
        #expect(tree.database.meta.customIcons.map(\.uuid) == [bySibling, byNested])
    }

    @Test("A 4.1 vault with no 4.1 feature logs a removed icon: the file stays 4.1 (G8)")
    func iconRemovalLoggedIn41WithoutFeature() throws {
        var tree = DatabaseEditTests.tree()
        // Added while 4.0: no timestamp, so nothing in the vault is a 4.1 feature once it is 4.1.
        let unused = tree.database.addCustomIcon([1], now: Self.now)
        tree.database.formatVersion = .init(major: 4, minor: 1)
        #expect(!tree.database.usesKDBX41Features)
        #expect(tree.database.removeUnusedCustomIcons(now: Self.later) == [unused])
        #expect(tree.database.deletedObjects.map(\.uuid) == [unused])
    }

    @Test("A 4.0 vault the next save writes as 4.1 (a tagged group) logs a removed icon (G8)")
    func iconRemovalLoggedWhenSavedAs41() throws {
        var tree = DatabaseEditTests.tree()
        let unused = tree.database.addCustomIcon([1], now: Self.now)
        var group = try #require(tree.database.group(tree.groupB))
        group.tagList = ["work"]
        try tree.database.update(group, now: Self.now)
        #expect(try KDBXDatabase.outputVersion(for: tree.database) == .init(major: 4, minor: 1))
        #expect(tree.database.removeUnusedCustomIcons(now: Self.later) == [unused])
        #expect(tree.database.deletedObjects.map(\.uuid) == [unused])
    }

    // MARK: Round trip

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
        let saved = try KDBXDatabase.save(tree.database, key: key, options: .tests())
        let reopened = try KDBXDatabase.open(saved, key: key, options: .tests())
        let entry = try #require(reopened.entry(tree.entryA))
        #expect(entry.tagList == ["bank"])
        #expect(entry.customIconUUID == icon)
        #expect(entry.binaries.map(\.key) == ["id.p12"])
        #expect(entry.binaries.first.flatMap(reopened.binary)?.content == [7, 7, 7])
        #expect(reopened.meta.customIcons.map(\.data) == [[0x89, 0x50, 0x4E, 0x47]])
        #expect(reopened.formatVersion == .init(major: 4, minor: 0))
    }
}
