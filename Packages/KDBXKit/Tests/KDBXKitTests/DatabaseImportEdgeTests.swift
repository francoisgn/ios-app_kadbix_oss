// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit
import Testing

/// Import edge cases found in review of #241: pool flags (KDBX-NOTES G6), unused custom icons (G8), removal of failed
/// copies on a vault that changed since the verification, or whose groups repeat a UUID (G4).
@Suite("Import edge cases")
struct DatabaseImportEdgeTests {
    static let now = DatabaseEditTests.now

    @Test("Attachments: the source binary's whole flag byte is kept, and a binary differing only by unknown bits is not shared")
    func attachmentFlagByte() throws {
        var source = try DatabaseImportTests.source()
        let flags = InnerBinary.protectFlag | 0x02
        source.database.binaries[1] = InnerBinary(flags: flags, content: [4, 5])
        var target = try DatabaseImportTests.target()
        target.database.binaries.append(InnerBinary(flags: InnerBinary.protectFlag, content: [4, 5]))
        let result = try target.database.importEntries(from: source.database, options: DatabaseImportTests.options, now: Self.now)
        let top = try #require(target.database.entry(result.entries[0].uuid))
        let ref = try #require(top.binaries.first { $0.key == "b.bin" }?.ref)
        #expect(target.database.binaries[ref].flags == flags)
        #expect(target.database.binaries[ref].content == [4, 5])
        #expect(ref != 1)
    }

    /// The source with an icon only its root group uses and one only its folder "A" uses.
    static let rootIcon: [UInt8] = [6, 6]
    static let folderIcon: [UInt8] = [5, 5]

    static func sourceWithGroupIcons() throws -> DatabaseImportTests.Source {
        var source = try DatabaseImportTests.source()
        let rootIcon = UUID()
        let folderIcon = UUID()
        source.database.meta.customIcons += [
            CustomIcon(uuid: rootIcon, data: Self.rootIcon), CustomIcon(uuid: folderIcon, data: Self.folderIcon)
        ]
        source.database.root.customIconUUID = rootIcon
        source.database.root.groups[0].customIconUUID = folderIcon
        return source
    }

    @Test("Custom icons: an icon only a group the import does not add uses is not added to the vault", arguments: [
        ImportDestination.rootFlat, .rootKeepingFolders, .dedicatedGroup(name: "Import")
    ])
    func groupOnlyIcons(destination: ImportDestination) throws {
        let source = try Self.sourceWithGroupIcons()
        var target = try DatabaseImportTests.target()
        try target.database.importEntries(from: source.database, options: .init(destination: destination), now: Self.now)
        let images = target.database.meta.customIcons.map(\.data)
        // The source root group is never added; folder "A" is added only into a dedicated group (the vault has an "A").
        #expect(!images.contains(Self.rootIcon))
        #expect(images.contains(Self.folderIcon) == (destination == .dedicatedGroup(name: "Import")))
        // The icons the imported entries use are there.
        #expect(images.contains([9, 9, 9]))
        #expect(images.contains([7, 7]))
    }

    @Test("Removing failed copies rechecks each one: a copy repaired since the verification stays, and is not retried")
    func removeRechecks() throws {
        let source = try DatabaseImportTests.source()
        var target = try DatabaseImportTests.target()
        let result = try target.database.importEntries(from: source.database, options: DatabaseImportTests.options, now: Self.now)
        var vault = try DatabaseImportVerifyTests.reread(target.database)
        let good = try #require(vault.entry(result.entries[0].uuid))
        var bad = good
        bad.fields[1].value = .secret("tampered")
        vault.replaceForTest(bad)
        let verification = vault.verifyImport(result)
        try #require(verification.failedSourceUUIDs == [source.top])
        vault.replaceForTest(good)
        #expect(vault.removeFailedImports(verification, now: Self.now).isEmpty)
        #expect(vault.firstEntry(good.uuid) != nil)
        #expect(vault.deletedObjects.isEmpty)
    }

    @Test("Removing failed copies: a mismatched copy gone from the vault since the verification is still retried")
    func removeRetriesVanished() throws {
        let source = try DatabaseImportTests.source()
        var target = try DatabaseImportTests.target()
        let result = try target.database.importEntries(from: source.database, options: DatabaseImportTests.options, now: Self.now)
        var vault = try DatabaseImportVerifyTests.reread(target.database)
        var bad = try #require(vault.entry(result.entries[0].uuid))
        bad.fields[1].value = .secret("tampered")
        vault.replaceForTest(bad)
        let verification = vault.verifyImport(result)
        try #require(verification.failedSourceUUIDs == [source.top])
        let location = try #require(TreeIndex(vault.root).entryLocation(bad.uuid))
        _ = Database.modify(&vault.root, path: location.group[...]) { $0.entries.remove(at: location.index) }
        #expect(vault.removeFailedImports(verification, now: Self.now) == [source.top])
        #expect(vault.deletedObjects.isEmpty)
    }

    @Test("Removing failed copies: an object that took a missing copy's UUID since the verification is left alone")
    func removeLeavesNewcomer() throws {
        let source = try DatabaseImportTests.source()
        var target = try DatabaseImportTests.target()
        let result = try target.database.importEntries(from: source.database, options: DatabaseImportTests.options, now: Self.now)
        var vault = try DatabaseImportVerifyTests.reread(target.database)
        let uuid = result.entries[0].uuid
        let location = try #require(TreeIndex(vault.root).entryLocation(uuid))
        _ = Database.modify(&vault.root, path: location.group[...]) { $0.entries.remove(at: location.index) }
        let verification = vault.verifyImport(result)
        try #require(verification.items[0].check == .missing)
        vault.root.entries.append(DatabaseEditTests.entry("newcomer", uuid: uuid))
        #expect(vault.removeFailedImports(verification, now: Self.now) == [source.top])
        #expect(DatabaseEditTests.title(vault.firstEntry(uuid)) == "newcomer")
        #expect(vault.deletedObjects.isEmpty)
    }

    @Test("Removing failed copies finds them below a group whose UUID repeats (G4)")
    func removeBelowRepeatedGroup() throws {
        let source = try DatabaseImportTests.source()
        var target = try DatabaseImportTests.target()
        var twin = Group(uuid: target.groupA, name: "Z")
        twin.entries = [DatabaseEditTests.entry("z1", uuid: UUID())]
        target.database.root.groups.append(twin)
        let result = try target.database.importEntries(from: source.database, options: .init(destination: .rootKeepingFolders),
                                                       now: Self.now)
        let inA = try #require(result.entries.first { $0.sourceUUID == source.inA })
        let index = try #require(target.database.root.groups[0].entries.firstIndex { $0.uuid == inA.uuid })
        target.database.root.groups[0].entries[index].fields[1].value = .secret("tampered")
        let verification = target.database.verifyImport(result)
        try #require(verification.failedSourceUUIDs == [source.inA])
        #expect(target.database.removeFailedImports(verification, now: Self.now) == [source.inA])
        #expect(target.database.firstEntry(inA.uuid) == nil)
        #expect(target.database.deletedObjects.map(\.uuid) == [inA.uuid])
    }

    @Test("A source group with the UUID the vault names as its missing bin gets a new one: the import never makes a recycle bin")
    func danglingBin() throws {
        let source = try DatabaseImportTests.source()
        var target = try DatabaseImportTests.target()
        target.database.meta.recycleBinUUID = source.groupA
        #expect(target.database.recycleBinGroup == nil)
        let result = try target.database.importEntries(
            from: source.database, options: DatabaseImportTests.options, now: DatabaseImportTests.now)
        #expect(target.database.recycleBinGroup == nil)
        #expect(target.database.group(result.group)?.groups.map(\.name) == ["A"])
        target.database.emptyRecycleBin(now: DatabaseImportTests.now)
        #expect(target.database.verifyImport(result).isFullyVerified)
    }
}
