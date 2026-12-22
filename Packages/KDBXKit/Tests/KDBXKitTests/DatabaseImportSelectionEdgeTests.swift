// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit
import Testing

/// Malformed or edge sources under an import selection (#261, KDBX-NOTES G29): conflicts agree with refusals, a chosen
/// UUID names one object, and what is not copied leaves no trace in the vault.
@Suite("Import selection edge cases")
struct DatabaseImportSelectionEdgeTests {
    static let now = DatabaseEditTests.now
    static let dedicated = ImportDestination.dedicatedGroup(name: "Import")

    /// The import is refused with `error`, the vault unchanged, and `importConflicts` has nothing to ask about.
    static func expectRefused(_ selection: Set<UUID>, of source: Database, into vault: Database, _ error: DatabaseImportError) {
        var target = vault
        #expect(throws: error) {
            try target.importEntries(from: source, options: .init(destination: dedicated, selection: selection), now: now)
        }
        #expect(ModelDump.text(target) == ModelDump.text(vault))
        #expect(vault.importConflicts(from: source, selection: selection).isEmpty)
    }

    // MARK: Conflicts and refusals

    @Test("A known colliding entry beside an unknown UUID: no conflict to ask about, as the import is refused")
    func mixedSelection() throws {
        var source = try DatabaseImportTests.source()
        let target = try DatabaseImportTests.target()
        source.database.root.entries[0].uuid = target.entryA
        let stranger = UUID()
        #expect(target.database.importConflicts(from: source.database, selection: [target.entryA]).map(\.uuid) == [target.entryA])
        Self.expectRefused([target.entryA, stranger], of: source.database, into: target.database, .unknownSelection([stranger]))
    }

    // MARK: Ambiguous UUIDs

    @Test("A chosen UUID repeated by two entries (G4) is refused, even when the vault has it")
    func repeatedEntry() throws {
        var source = try DatabaseImportTests.source()
        let target = try DatabaseImportTests.target()
        source.database.root.entries[0].uuid = target.entryA
        source.database.root.groups[0].entries[0].uuid = target.entryA
        Self.expectRefused([target.entryA, source.inSub], of: source.database, into: target.database,
                           .ambiguousSelection([target.entryA]))
    }

    @Test("A chosen UUID repeated by two groups (G4) is refused")
    func repeatedGroup() throws {
        var source = try DatabaseImportTests.source()
        source.database.root.groups.append(Group(uuid: source.groupA, name: "Twin"))
        Self.expectRefused([source.groupA], of: source.database, into: try DatabaseImportTests.target().database,
                           .ambiguousSelection([source.groupA]))
    }

    @Test("A chosen UUID shared by a group and an entry (G27) is refused, wherever the entry is", arguments: [true, false])
    func groupAndEntry(entryInsideGroup: Bool) throws {
        var source = try DatabaseImportTests.source()
        if entryInsideGroup {
            source.database.root.groups[0].entries[0].uuid = source.groupA
        } else {
            source.database.root.entries[0].uuid = source.groupA
        }
        Self.expectRefused([source.groupA], of: source.database, into: try DatabaseImportTests.target().database,
                           .ambiguousSelection([source.groupA]))
    }

    @Test("A UUID repeated only in the source's recycle bin names one object: imported")
    func repeatedInBin() throws {
        var source = try DatabaseImportTests.source()
        let bin = try #require(source.database.root.groups.firstIndex { $0.uuid == source.bin })
        source.database.root.groups[bin].entries[0].uuid = source.top
        var target = try DatabaseImportTests.target()
        let result = try target.database.importEntries(
            from: source.database, options: .init(destination: Self.dedicated, selection: [source.top]), now: Self.now)
        #expect(result.entries.map(\.uuid) == [source.top])
    }

    @Test("A repeated UUID that is not itself chosen refuses nothing: its group's whole content comes")
    func repeatedNotChosen() throws {
        var source = try DatabaseImportTests.source()
        source.database.root.groups[0].entries.append(source.database.root.groups[0].entries[0])
        for selection: Set<UUID>? in [nil, [source.groupA]] {
            var target = try DatabaseImportTests.target()
            let result = try target.database.importEntries(
                from: source.database, options: .init(destination: Self.dedicated, selection: selection), now: Self.now)
            #expect(result.entries.filter { $0.sourceUUID == source.inA }.count == 2)
        }
    }

    // MARK: Traces of what is not copied

    @Test("An excluded group that shares a chosen object's UUID in no way takes it: the copy keeps its UUID")
    func excludedGroupUUID() throws {
        var source = try DatabaseImportTests.source()
        // Before group A in document order, not chosen, with the UUID of group A's entry.
        source.database.root.groups.insert(Group(uuid: source.inA, name: "Excluded"), at: 0)
        var target = try DatabaseImportTests.target()
        let result = try target.database.importEntries(
            from: source.database, options: .init(destination: Self.dedicated, selection: [source.groupA]), now: Self.now)
        #expect(result.entries.map(\.uuid) == [source.inA, source.inSub])
    }

    @Test("An excluded group's icon with the same image does not replace the copied entry's own icon")
    func excludedGroupSameImage() throws {
        var source = try DatabaseImportTests.source()
        let excluded = UUID()
        // Before the entry's icon in `Meta/CustomIcons`, so mapped first if it were staged.
        source.database.meta.customIcons.insert(CustomIcon(uuid: excluded, data: [9, 9, 9], name: "Excluded"), at: 0)
        source.database.root.groups[0].customIconUUID = excluded
        var target = try DatabaseImportTests.target()
        try target.database.importEntries(
            from: source.database, options: .init(destination: Self.dedicated, selection: [source.top]), now: Self.now)
        #expect(target.database.entry(source.top)?.customIconUUID == source.ownIcon)
        #expect(target.database.meta.customIcons.map(\.uuid) == [source.ownIcon])
    }

    /// Who uses the source icon whose UUID the vault references without having it.
    enum IconUser: CaseIterable, Sendable {
        case excludedGroup, sourceRoot, mergedGroup, flattenedGroup, copiedEntry
    }

    @Test("An icon reference the vault already had dangling is never resolved by an import", arguments: IconUser.allCases)
    func danglingVaultIcon(user: IconUser) throws {
        var source = try DatabaseImportTests.source()
        let icon = UUID()
        source.database.meta.customIcons.append(CustomIcon(uuid: icon, data: [4, 2]))
        var options = ImportOptions(destination: Self.dedicated)
        switch user {
        case .excludedGroup:
            source.database.root.groups[0].customIconUUID = icon
            options.selection = [source.top]
        case .sourceRoot:
            source.database.root.customIconUUID = icon
        case .mergedGroup:
            source.database.root.groups[0].customIconUUID = icon
            options.destination = .rootKeepingFolders
        case .flattenedGroup:
            source.database.root.groups[0].customIconUUID = icon
            options.destination = .rootFlat
        case .copiedEntry:
            source.database.root.entries[0].customIconUUID = icon
        }
        var target = try DatabaseImportTests.target().database
        target.root.entries[0].customIconUUID = icon
        let vaultEntry = target.root.entries[0].uuid
        let result = try target.importEntries(from: source.database, options: options, now: Self.now)
        #expect(target.entry(vaultEntry)?.customIconUUID == icon)
        #expect(!target.meta.customIcons.contains { $0.uuid == icon })
        // The image is in the vault only for a copy that uses it.
        let users = target.meta.customIcons.filter { $0.data == [4, 2] }.map(\.uuid)
        #expect(users.count == (user == .copiedEntry ? 1 : 0))
        if user == .copiedEntry {
            #expect(target.entry(result.entries[0].uuid)?.customIconUUID == users.first)
        }
    }
}
