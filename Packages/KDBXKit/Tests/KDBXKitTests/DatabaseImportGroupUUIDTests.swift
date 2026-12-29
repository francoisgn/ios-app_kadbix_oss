// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit
import Testing

/// Only the source groups an import adds to the vault take a UUID and an icon (#269, KDBX-NOTES G29): a group merged by
/// name, flattened, or the source root has no claim on the UUID of a copied entry.
@Suite("Import group UUIDs")
struct DatabaseImportGroupUUIDTests {
    static let now = DatabaseEditTests.now
    static let dedicated = ImportDestination.dedicatedGroup(name: "Import")

    static func copies(
        of source: Database, into vault: inout Database, _ destination: ImportDestination
    ) throws -> [UUID: UUID] {
        let result = try vault.importEntries(from: source, options: .init(destination: destination), now: now)
        return Dictionary(uniqueKeysWithValues: result.entries.map { ($0.sourceUUID, $0.uuid) })
    }

    @Test("The source root shares an entry's UUID, dedicated group: the copy keeps it")
    func sourceRoot() throws {
        var source = try DatabaseImportTests.source()
        source.database.root.uuid = source.inA
        var vault = try DatabaseImportTests.target().database
        let copies = try Self.copies(of: source.database, into: &vault, Self.dedicated)
        #expect(copies[source.inA] == source.inA)
    }

    @Test("A folder merged by name shares a copied entry's UUID: the copy keeps it", arguments: [false, true])
    func mergedFolder(intoGroup: Bool) throws {
        var source = try DatabaseImportTests.source()
        source.database.root.groups[0].uuid = source.inA
        let target = try DatabaseImportTests.target()
        var vault = target.database
        let destination = intoGroup ? ImportDestination.group(vault.root.uuid) : .rootKeepingFolders
        let copies = try Self.copies(of: source.database, into: &vault, destination)
        #expect(copies[source.inA] == source.inA)
    }

    @Test("Flat: a source group shares a copied entry's UUID: the copy keeps it", arguments: 0..<3)
    func flat(level: Int) throws {
        var source = try DatabaseImportTests.source()
        switch level {
        case 0: source.database.root.uuid = source.top
        case 1: source.database.root.groups[0].uuid = source.inA
        default: source.database.root.groups[0].groups[0].uuid = source.inSub
        }
        var vault = try DatabaseImportTests.target().database
        let copies = try Self.copies(of: source.database, into: &vault, .rootFlat)
        #expect(copies.allSatisfy { $0.key == $0.value })
    }

    @Test("A folder merged into one the same import added takes no UUID either", arguments: [false, true])
    func mergedIntoAdded(firstHasBinUUID: Bool) throws {
        var source = try DatabaseImportTests.source()
        let target = try DatabaseImportTests.target()
        var vault = target.database
        let bin = UUID()
        vault.root.groups.append(Group(uuid: bin, name: "Bin"))
        vault.meta.recycleBinUUID = bin
        // Two source "A" merge into the vault's A; the first adds "Sub", into which the second's "Sub" merges, even when
        // the first's source UUID is the vault bin's (it gets a new one, so it is not mistaken for the bin).
        if firstHasBinUUID { source.database.root.groups[0].groups[0].uuid = bin }
        var twin = Group(uuid: UUID(), name: "A")
        twin.groups = [Group(uuid: source.inSub, name: "Sub")]
        source.database.root.groups.insert(twin, at: 1)
        // After the twin in document order, so the twin's "Sub" would take its UUID first.
        var last = Group(uuid: UUID(), name: "Last")
        last.entries = source.database.root.groups[0].groups[0].entries
        source.database.root.groups[0].groups[0].entries = []
        source.database.root.groups.insert(last, at: 2)
        let copies = try Self.copies(of: source.database, into: &vault, .rootKeepingFolders)
        #expect(copies[source.inSub] == source.inSub)
    }

    @Test("An added group that shares a copied entry's UUID still takes it first",
          arguments: [dedicated, .rootKeepingFolders])
    func addedGroupFirst(destination: ImportDestination) throws {
        var source = try DatabaseImportTests.source()
        source.database.root.groups[0].groups[0].uuid = source.inSub
        var vault = try DatabaseImportTests.target().database
        let copies = try Self.copies(of: source.database, into: &vault, destination)
        #expect(copies[source.inSub] != source.inSub)
        var added: [UUID] = []
        Database.forEachGroup(vault.root) { added.append($0.uuid) }
        #expect(added.contains(source.inSub))
    }

    @Test("A group not added does not replace a copied entry's icon with its own of the same image",
          arguments: [ImportDestination.rootKeepingFolders, .rootFlat])
    func notAddedGroupIcon(destination: ImportDestination) throws {
        var source = try DatabaseImportTests.source()
        let groupIcon = UUID()
        // Before the entry's icon in `Meta/CustomIcons`, so mapped first if it were staged.
        source.database.meta.customIcons.insert(CustomIcon(uuid: groupIcon, data: [9, 9, 9]), at: 0)
        source.database.root.groups[0].customIconUUID = groupIcon
        var vault = try DatabaseImportTests.target().database
        let copies = try Self.copies(of: source.database, into: &vault, destination)
        let top = try #require(copies[source.top])
        #expect(vault.entry(top)?.customIconUUID == source.ownIcon)
        #expect(!vault.meta.customIcons.contains { $0.uuid == groupIcon })
    }
}
