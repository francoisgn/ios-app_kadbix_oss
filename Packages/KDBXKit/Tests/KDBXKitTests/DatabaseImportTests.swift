// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit
import Testing

/// Import into a vault (#240, epic #239 decisions 3 and 4): destination modes, UUID policy, attachments, custom icons,
/// recycle bin, deleted objects, KDBX 3.1 sources; verification on the re-read vault: `DatabaseImportVerifyTests`.
@Suite("Import into a vault")
struct DatabaseImportTests {
    static let now = DatabaseEditTests.now
    static let options = ImportOptions(destination: .dedicatedGroup(name: "Import"))

    // MARK: Destinations

    @Test("Dedicated group: a new root group with the source tree inside; the recycle bin is not imported")
    func dedicatedGroup() throws {
        let source = try Self.source()
        var target = try Self.target()
        let result = try target.database.importEntries(from: source.database, options: Self.options, now: Self.now)
        try #require(result.entries.count >= 3)
        let imported = try #require(target.database.group(result.group))
        #expect(imported.name == "Import")
        #expect(target.database.parent(ofGroup: result.group) == target.root)
        #expect(imported.times?.creation == Self.now)
        #expect(Self.titles(imported) == ["top"])
        #expect(imported.groups.map(\.name) == ["A"])
        #expect(Self.titles(Self.child(imported, "A")) == ["inA"])
        #expect(Self.titles(Self.child(Self.child(imported, "A"), "Sub")) == ["inSub"])
        #expect(result.entries.map(\.sourceUUID) == [source.top, source.inA, source.inSub])
        #expect(result.entries.map(\.uuid) == [source.top, source.inA, source.inSub])
        #expect(result.recycleBinEntries == [source.binned])
        #expect(target.database.firstEntry(source.binned) == nil)
        // The source's groups keep their UUIDs when free; the target's own tree is untouched.
        #expect(target.database.group(source.groupA)?.name == "A")
        #expect(DatabaseEditTests.title(target.database.entry(target.entryB)) == "b1")
        #expect(target.database.deletedObjects.isEmpty)
    }

    @Test("Dedicated group: a root group with the same name gives the new one a suffix (2), then (3)")
    func dedicatedGroupSuffix() throws {
        let source = try Self.source()
        var target = try Self.target()
        let options = ImportOptions(destination: .dedicatedGroup(name: "A"))
        let first = try target.database.importEntries(from: source.database, options: options, now: Self.now)
        let second = try target.database.importEntries(from: source.database, options: options, now: Self.now)
        #expect(target.database.group(first.group)?.name == "A (2)")
        #expect(target.database.group(second.group)?.name == "A (3)")
    }

    @Test("Dedicated group: an empty or white-space name is refused, the vault unchanged")
    func emptyName() throws {
        let source = try Self.source()
        var target = try Self.target()
        let before = ModelDump.text(target.database)
        for name in ["", "  "] {
            #expect(throws: DatabaseImportError.emptyGroupName) {
                try target.database.importEntries(from: source.database, options: .init(destination: .dedicatedGroup(name: name)),
                                                  now: Self.now)
            }
        }
        #expect(ModelDump.text(target.database) == before)
    }

    @Test("Root keeping folders: a same-name group is reused (the recycle bin never), new ones are added")
    func rootKeepingFolders() throws {
        let source = try Self.source()
        var target = try Self.target()
        // A target recycle bin named like a source group must not receive it.
        var targetBin = Group(uuid: UUID(), name: "Sub")
        targetBin.times = Times(creation: Self.now)
        try target.database.add(targetBin, to: target.groupA, now: Self.now)
        target.database.meta.recycleBinUUID = targetBin.uuid
        let result = try target.database.importEntries(
            from: source.database, options: .init(destination: .rootKeepingFolders), now: Self.now)
        try #require(result.entries.count >= 3)
        #expect(result.group == target.root)
        let root = target.database.root
        #expect(Self.titles(root) == ["r1", "top"])
        #expect(root.groups.map(\.name) == ["A"])
        let groupA = try #require(target.database.group(target.groupA))
        #expect(Self.titles(groupA) == ["a1", "inA"])
        try #require(groupA.groups.map(\.name) == ["B", "Sub", "Sub"])
        #expect(target.database.group(targetBin.uuid)?.entries.isEmpty == true)
        #expect(Self.titles(groupA.groups[2]) == ["inSub"])
    }

    @Test("Root flat: every entry at the root, no group added")
    func rootFlat() throws {
        let source = try Self.source()
        var target = try Self.target()
        let groupsBefore = target.database.root.groups.count
        let result = try target.database.importEntries(from: source.database, options: .init(destination: .rootFlat), now: Self.now)
        try #require(result.entries.count >= 3)
        #expect(result.group == target.root)
        #expect(Self.titles(target.database.root) == ["r1", "top", "inA", "inSub"])
        #expect(target.database.root.groups.count == groupsBefore)
        #expect(target.database.group(source.groupA) == nil)
    }

    // MARK: UUID policy

    @Test("Keep both: a colliding entry and its history get a new UUID; the existing one is untouched; digests match")
    func keepBoth() throws {
        var source = try Self.source()
        var target = try Self.target()
        // "top" takes the UUID of the target's entry "a1"; group A takes the target's group A UUID.
        var top = try #require(source.database.firstEntry(source.top))
        top.uuid = target.entryA
        for index in top.history.indices { top.history[index].uuid = target.entryA }
        source.database.root.entries[0] = top
        source.database.root.groups[0].uuid = target.groupB
        let existing = ModelDump.text(of: try #require(target.database.entry(target.entryA)))
        let result = try target.database.importEntries(from: source.database, options: Self.options, now: Self.now)
        try #require(result.entries.count >= 3)
        let imported = try #require(result.entries.first { $0.sourceUUID == target.entryA })
        #expect(imported.uuid != target.entryA)
        let copy = try #require(target.database.entry(imported.uuid))
        #expect(copy.history.allSatisfy { $0.uuid == imported.uuid })
        #expect(ModelDump.text(of: try #require(target.database.entry(target.entryA))) == existing)
        #expect(target.database.digest(of: copy, includingUUID: false) == source.database.digest(of: top, includingUUID: false))
        // The colliding group got a new UUID too; the target's group B is untouched.
        let importedA = try #require(Self.child(target.database.group(result.group), "A"))
        #expect(importedA.uuid != target.groupB)
        #expect(target.database.group(target.groupB)?.name == "B")
        #expect(target.database.repeatedUUIDs.isEmpty)
    }

    @Test("Merge is refused with a typed error until LOT-016 (#25), the vault unchanged")
    func mergeRefused() throws {
        let source = try Self.source()
        var target = try Self.target()
        let before = ModelDump.text(target.database)
        let options = ImportOptions(destination: .rootFlat, uuidPolicy: .merge)
        #expect(throws: DatabaseImportError.mergeUnavailable) {
            try target.database.importEntries(from: source.database, options: options, now: Self.now)
        }
        #expect(ModelDump.text(target.database) == before)
    }

    @Test("Ask: unresolved conflicts are returned and nothing changes; resolved ones skip or keep both")
    func ask() throws {
        var source = try Self.source()
        var target = try Self.target()
        // "inA" takes the target entry a1's UUID; an identical copy of r1 is added to the source.
        source.database.root.groups[0].entries[0].uuid = target.entryA
        let copyOfR1 = try #require(target.database.entry(target.rootEntry))
        source.database.root.entries.append(copyOfR1)
        let conflicts = target.database.importConflicts(from: source.database)
        #expect(conflicts == [ImportConflict(uuid: target.rootEntry, isIdentical: true),
                              ImportConflict(uuid: target.entryA, isIdentical: false)])
        let before = ModelDump.text(target.database)
        #expect(throws: DatabaseImportError.unresolvedConflicts(conflicts)) {
            try target.database.importEntries(from: source.database, options: .init(destination: .rootFlat, uuidPolicy: .ask),
                                              now: Self.now)
        }
        #expect(throws: DatabaseImportError.unresolvedConflicts([conflicts[1]])) {
            try target.database.importEntries(
                from: source.database,
                options: .init(destination: .rootFlat, uuidPolicy: .ask, resolutions: [target.rootEntry: .skip]), now: Self.now)
        }
        #expect(ModelDump.text(target.database) == before)
        let result = try target.database.importEntries(
            from: source.database,
            options: .init(destination: .rootFlat, uuidPolicy: .ask, resolutions: [target.rootEntry: .skip, target.entryA: .keepBoth]),
            now: Self.now)
        try #require(result.entries.count >= 3)
        #expect(result.skipped == [target.rootEntry])
        #expect(Self.titles(target.database.root) == ["r1", "top", "inA", "inSub"])
        #expect(result.entries.first { $0.sourceUUID == target.entryA }?.uuid != target.entryA)
    }

    @Test("Same file identity for source and vault: refused, the vault unchanged; different identities: imported")
    func sameFile() throws {
        let source = try Self.source()
        var target = try Self.target()
        let before = ModelDump.text(target.database)
        #expect(throws: DatabaseImportError.sameFile) {
            try target.database.importEntries(
                from: source.database, options: .init(destination: .rootFlat, sourceIdentity: "file-1", targetIdentity: "file-1"),
                now: Self.now)
        }
        #expect(ModelDump.text(target.database) == before)
        try target.database.importEntries(
            from: source.database, options: .init(destination: .rootFlat, sourceIdentity: "file-2", targetIdentity: "file-1"),
            now: Self.now)
        #expect(target.database.root.entries.count == 4)
    }

    // MARK: Pool, icons, deleted objects

    @Test("Attachments: re-indexed into the vault pool, an identical content shared, the protection flag kept")
    func attachments() throws {
        let source = try Self.source()
        var target = try Self.target()
        let result = try target.database.importEntries(from: source.database, options: Self.options, now: Self.now)
        try #require(result.entries.count >= 3)
        // [1, 2, 3] was already in the vault: only [4, 5] is added.
        #expect(target.database.binaries.map(\.content) == [[1, 2, 3], [4, 5]])
        #expect(target.database.binaries[1].protectInMemory)
        let top = try #require(target.database.entry(result.entries[0].uuid))
        #expect(top.binaries.map(\.ref) == [0, 1])
        #expect(top.history[0].binaries.map(\.ref) == [1])
        #expect(target.database.entry(result.entries[1].uuid)?.binaries.map(\.ref) == [0])
        // A save keeps them: nothing imported is released.
        let key = try KDBXSaveTests.key()
        let reread = try KDBXDatabase.open(KDBXDatabase.save(target.database, key: key, options: .tests()), key: key, options: .tests())
        #expect(reread.binaries.map(\.content) == [[1, 2, 3], [4, 5]])
    }

    @Test("Custom icons: same image reused, a UUID taken by another image gets a new UUID, a free UUID is kept")
    func customIcons() throws {
        var target = try Self.target()
        let taken = target.database.addCustomIcon([1], now: Self.now)
        let sameImage = target.database.addCustomIcon([9, 9, 9], now: Self.now)
        let source = try Self.source(sharedIcon: taken)
        let result = try target.database.importEntries(from: source.database, options: Self.options, now: Self.now)
        try #require(result.entries.count >= 3)
        let top = try #require(target.database.entry(result.entries[0].uuid))
        let inA = try #require(target.database.entry(result.entries[1].uuid))
        #expect(top.customIconUUID == sameImage)
        #expect(inA.customIconUUID != taken)
        #expect(target.database.meta.customIcons.first { $0.uuid == inA.customIconUUID }?.data == [7, 7])
        #expect(target.database.meta.customIcons.first { $0.uuid == taken }?.data == [1])
        #expect(target.database.meta.customIcons.count == 3)

        var other = try Self.target()
        let free = try Self.source()
        try other.database.importEntries(from: free.database, options: Self.options, now: Self.now)
        #expect(other.database.meta.customIcons.map(\.uuid) == [free.ownIcon, free.sharedIcon])
    }

    @Test("Deleted objects: the source's are not imported; an entry the vault logged as deleted gets a new UUID")
    func deletedObjects() throws {
        let source = try Self.source()
        var target = try Self.target()
        target.database.deletedObjects = [DeletedObject(uuid: source.inSub, deletionTime: Self.now)]
        // A UUID only logged as deleted is no conflict to ask about.
        #expect(target.database.importConflicts(from: source.database).isEmpty)
        let result = try target.database.importEntries(from: source.database, options: Self.options, now: Self.now)
        try #require(result.entries.count >= 3)
        #expect(target.database.deletedObjects.map(\.uuid) == [source.inSub])
        let inSub = try #require(result.entries.first { $0.sourceUUID == source.inSub })
        #expect(inSub.uuid != source.inSub)
    }

    @Test("A KDBX 3.1 source is imported into a 4.x vault, saved, re-read and fully verified")
    func kdbx31Source() throws {
        let source = try Database(payload: DatabaseFixtureTests.kdbx31Payload(), options: .tests())
        #expect(source.formatVersion.major == 3)
        var target = try Self.target()
        let result = try target.database.importEntries(from: source, options: Self.options, now: Self.now)
        try #require(result.entries.count >= 3)
        #expect(!result.entries.isEmpty)
        let key = try KDBXSaveTests.key()
        let reread = try KDBXDatabase.open(KDBXDatabase.save(target.database, key: key, options: .tests()), key: key, options: .tests())
        #expect(reread.formatVersion.major == 4)
        let verification = reread.verifyImport(result)
        #expect(verification.items.count == result.entries.count)
        #expect(verification.isFullyVerified)
        #expect(reread.binaries.contains { $0.content == source.binaries[0].content })
    }

    // MARK: Flat records

    @Test("Flat records: entries with new UUIDs and times now, folders by path, or at the root when flat")
    func flatRecords() throws {
        var target = try Self.target()
        let records = [
            FlatRecord(fields: [EntryField(key: "Title", value: .plain("one")), EntryField(key: "Password", value: .secret("p1"))]),
            FlatRecord(groupPath: ["A", "Deep"], fields: [EntryField(key: "Title", value: .plain("two"))]),
            FlatRecord(groupPath: ["A"], fields: [EntryField(key: "Title", value: .plain("three"))])
        ]
        let result = try target.database.importRecords(records, options: .init(destination: .rootKeepingFolders), now: Self.now)
        try #require(result.entries.count >= 3)
        #expect(result.entries.count == 3)
        #expect(Self.titles(target.database.root) == ["r1", "one"])
        let groupA = try #require(target.database.group(target.groupA))
        #expect(Self.titles(groupA) == ["a1", "three"])
        #expect(Self.titles(Self.child(groupA, "Deep")) == ["two"])
        #expect(target.database.entry(result.entries[0].uuid)?.times?.creation == Self.now)
        #expect(target.database.entry(result.entries[0].uuid)?.field("Password")?.value.isProtected == true)

        var flat = try Self.target()
        try flat.database.importRecords(records, options: .init(destination: .rootFlat), now: Self.now)
        #expect(Self.titles(flat.database.root) == ["r1", "one", "two", "three"])
    }
}
