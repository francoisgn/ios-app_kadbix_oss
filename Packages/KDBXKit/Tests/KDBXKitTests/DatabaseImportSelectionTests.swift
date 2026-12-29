// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit
import Testing

/// Copying another KDBX file into the open vault (#159, epic #239): the user's choice of entries and groups
/// (`ImportOptions.selection`, UUIDs kept, unlike a retry), and the whole path on real saved files: a source protected
/// by a password, a key file, both, or an empty password (epic #239 decision 2), opened, imported, saved, re-read and
/// verified. The source file is never written: the engine receives a parsed value, so there is no write path to test.
@Suite("Import from another KDBX file")
struct DatabaseImportSelectionTests {
    static let now = DatabaseEditTests.now

    static func options(_ selection: Set<UUID>?, destination: ImportDestination = .dedicatedGroup(name: "Import"))
        -> ImportOptions {
        ImportOptions(destination: destination, selection: selection)
    }

    // MARK: Selection

    @Test("Selected entries keep their UUIDs and come with the groups on their way; the others stay out")
    func selectedEntries() throws {
        let source = try DatabaseImportTests.source()
        var target = try DatabaseImportTests.target()
        let result = try target.database.importEntries(
            from: source.database, options: Self.options([source.inA]), now: Self.now)
        #expect(result.entries.map(\.sourceUUID) == [source.inA])
        #expect(result.entries.map(\.uuid) == [source.inA])
        let imported = try #require(target.database.group(result.group))
        #expect(DatabaseImportTests.titles(imported).isEmpty)
        #expect(imported.groups.map(\.name) == ["A"])
        let groupA = try #require(DatabaseImportTests.child(imported, "A"))
        #expect(DatabaseImportTests.titles(groupA) == ["inA"])
        #expect(groupA.uuid == source.groupA)
        #expect(groupA.groups.isEmpty)
        #expect(target.database.entry(source.top) == nil)
    }

    @Test("A selected group brings its whole subtree, empty folders included")
    func selectedGroup() throws {
        var source = try DatabaseImportTests.source()
        source.database.root.groups[0].groups.append(Group(uuid: UUID(), name: "Empty"))
        var target = try DatabaseImportTests.target()
        let result = try target.database.importEntries(
            from: source.database, options: Self.options([source.groupA]), now: Self.now)
        #expect(result.entries.map(\.uuid) == [source.inA, source.inSub])
        let groupA = try #require(DatabaseImportTests.child(target.database.group(result.group), "A"))
        #expect(groupA.groups.map(\.name) == ["Sub", "Empty"])
        #expect(DatabaseImportTests.titles(DatabaseImportTests.child(groupA, "Sub")) == ["inSub"])
    }

    @Test("Entries and groups selected together: the union, each entry once, in document order")
    func entriesAndGroups() throws {
        let source = try DatabaseImportTests.source()
        var target = try DatabaseImportTests.target()
        let result = try target.database.importEntries(
            from: source.database, options: Self.options([source.sub, source.inSub, source.top]), now: Self.now)
        #expect(result.entries.map(\.uuid) == [source.top, source.inSub])
    }

    @Test("Selecting the source root imports everything, as no selection does")
    func rootSelected() throws {
        let source = try DatabaseImportTests.source()
        var all = try DatabaseImportTests.target()
        var selected = try DatabaseImportTests.target()
        let whole = try all.database.importEntries(from: source.database, options: Self.options(nil), now: Self.now)
        let viaRoot = try selected.database.importEntries(
            from: source.database, options: Self.options([source.database.root.uuid]), now: Self.now)
        #expect(viaRoot.entries.map(\.uuid) == whole.entries.map(\.uuid))
        #expect(ModelDump.text(of: selected.database.root.groups.last?.groups as Any)
            == ModelDump.text(of: all.database.root.groups.last?.groups as Any))
    }

    @Test("Selected entries into an existing group of the vault, or flat at the root, keep their UUIDs", arguments: [
        true, false
    ])
    func otherDestinations(intoGroup: Bool) throws {
        let source = try DatabaseImportTests.source()
        var target = try DatabaseImportTests.target()
        let destination: ImportDestination = intoGroup ? .group(target.groupB) : .rootFlat
        let result = try target.database.importEntries(
            from: source.database, options: Self.options([source.top, source.inSub], destination: destination), now: Self.now)
        #expect(result.entries.map(\.uuid) == [source.top, source.inSub])
        let holder = try #require(target.database.group(intoGroup ? target.groupB : target.root))
        if intoGroup {
            #expect(DatabaseImportTests.titles(holder) == ["b1", "top"])
            #expect(DatabaseImportTests.titles(DatabaseImportTests.child(DatabaseImportTests.child(holder, "A"), "Sub"))
                == ["inSub"])
        } else {
            #expect(DatabaseImportTests.titles(holder) == ["r1", "top", "inSub"])
        }
    }

    @Test("A selected UUID the source does not hold outside its recycle bin refuses the import; the vault is unchanged")
    func unknownSelection() throws {
        let source = try DatabaseImportTests.source()
        let stranger = UUID()
        for selection: Set<UUID> in [[stranger, source.top], [source.binned], [source.bin]] {
            var target = try DatabaseImportTests.target()
            let before = ModelDump.text(target.database)
            let missing = selection.subtracting([source.top]).sorted { $0.uuidString < $1.uuidString }
            #expect(throws: DatabaseImportError.unknownSelection(missing)) {
                try target.database.importEntries(from: source.database, options: Self.options(selection), now: Self.now)
            }
            #expect(ModelDump.text(target.database) == before)
        }
    }

    @Test("An empty selection (nothing chosen) refuses the import; the vault is unchanged")
    func emptySelection() throws {
        let source = try DatabaseImportTests.source()
        var target = try DatabaseImportTests.target()
        let before = ModelDump.text(target.database)
        #expect(throws: DatabaseImportError.emptySelection) {
            try target.database.importEntries(from: source.database, options: Self.options([]), now: Self.now)
        }
        #expect(ModelDump.text(target.database) == before)
    }

    @Test("Under .ask, only the selected entries are conflicts to resolve")
    func conflictsOfSelection() throws {
        var source = try DatabaseImportTests.source()
        var target = try DatabaseImportTests.target()
        source.database.root.entries[0].uuid = target.entryA
        source.database.root.groups[0].entries[0].uuid = target.entryB
        #expect(target.database.importConflicts(from: source.database, selection: [source.groupA]).map(\.uuid)
            == [target.entryB])
        #expect(target.database.importConflicts(from: source.database).map(\.uuid) == [target.entryA, target.entryB])
        let options = ImportOptions(destination: .dedicatedGroup(name: "Import"), uuidPolicy: .ask,
                                    resolutions: [target.entryB: .keepBoth], selection: [source.groupA])
        let result = try target.database.importEntries(from: source.database, options: options, now: Self.now)
        #expect(result.entries.map(\.sourceUUID) == [target.entryB, source.inSub])
    }

    @Test("A retry after a selection gives a new UUID to the retried entry only (import.retry_uuid)")
    func retryAfterSelection() throws {
        let source = try DatabaseImportTests.source()
        var target = try DatabaseImportTests.target()
        let first = try target.database.importEntries(
            from: source.database, options: Self.options([source.top, source.inA]), now: Self.now)
        let retry = ImportOptions(destination: .group(first.group), selection: [source.top, source.inA],
                                  onlySourceEntries: [source.inA, source.inSub])
        let second = try target.database.importEntries(from: source.database, options: retry, now: Self.now)
        #expect(second.entries.map(\.sourceUUID) == [source.inA])
        #expect(second.entries.first?.uuid != source.inA)
    }

    @Test("A retry of a selected group imports only the retried entries, without the group's empty folders")
    func retryOfSelectedGroup() throws {
        var source = try DatabaseImportTests.source()
        source.database.root.groups[0].groups.append(Group(uuid: UUID(), name: "Empty"))
        var target = try DatabaseImportTests.target()
        let first = try target.database.importEntries(
            from: source.database, options: Self.options([source.groupA]), now: Self.now)
        let retry = ImportOptions(destination: .group(first.group), selection: [source.groupA],
                                  onlySourceEntries: [source.inSub])
        var retried = try DatabaseImportTests.target().database
        let second = try retried.importEntries(from: source.database, options: retry.with(destination: .rootFlat),
                                               now: Self.now)
        #expect(second.entries.map(\.sourceUUID) == [source.inSub])
        var folders = try DatabaseImportTests.target().database
        let placed = try folders.importEntries(
            from: source.database, options: retry.with(destination: .dedicatedGroup(name: "Retry")), now: Self.now)
        let groupA = try #require(DatabaseImportTests.child(folders.group(placed.group), "A"))
        #expect(groupA.entries.isEmpty)
        #expect(groupA.groups.map(\.name) == ["Sub"])
    }

    @Test("A partial selection, verified, never offers to delete the source; the whole source does")
    func gate() throws {
        let source = try DatabaseImportTests.source()
        for (selection, offered) in [(Set([source.top]), false), ([source.database.root.uuid], true)] {
            var target = try DatabaseImportTests.target().database
            let (result, verification) = try DatabaseImportGateTests.run(
                source.database, into: &target, options: Self.options(selection))
            #expect(verification.isFullyVerified)
            #expect(ImportSourceDeletionGate(result, verification).allowsSourceDeletion(in: target) == offered)
        }
    }

    // MARK: Real files

    /// How the source file is protected (epic #239 decision 2).
    enum Protection: String, CaseIterable, Sendable {
        case password, keyFile, both, emptyPassword

        func key(_ keyFile: KeyFile) throws -> CompositeKey {
            switch self {
            case .password: try CompositeKey(password: "source pass", keyFile: nil)
            case .keyFile: try CompositeKey(password: nil, keyFile: keyFile)
            case .both: try CompositeKey(password: "source pass", keyFile: keyFile)
            case .emptyPassword: try CompositeKey(password: "", keyFile: nil)
            }
        }

        /// A key that must not open it: one component off.
        func wrongKey(_ keyFile: KeyFile) throws -> CompositeKey {
            switch self {
            case .password: try CompositeKey(password: "source pas", keyFile: nil)
            case .keyFile: try CompositeKey(password: "", keyFile: keyFile)
            case .both: try CompositeKey(password: "source pass", keyFile: nil)
            case .emptyPassword: try CompositeKey(password: " ", keyFile: nil)
            }
        }
    }

    static func keyFile() throws -> KeyFile {
        try KeyFile(bytes: (0..<32).map { UInt8($0 * 7 & 0xFF) })
    }

    @Test("A protected source file: opened, imported, saved, re-read, verified, UUIDs and contents kept",
          arguments: Protection.allCases)
    func protectedSource(protection: Protection) throws {
        let keyFile = try Self.keyFile()
        let fixture = try DatabaseImportTests.source()
        let file = try KDBXDatabase.save(fixture.database, key: protection.key(keyFile), options: .tests())
        let source = try KDBXDatabase.open(file, key: protection.key(keyFile), options: .tests())
        var target = try DatabaseImportTests.target().database
        let result = try target.importEntries(from: source, options: Self.options(nil), now: Self.now)
        let reread = try DatabaseImportVerifyTests.reread(target)
        #expect(reread.verifyImport(result).isFullyVerified)
        #expect(result.entries.map(\.uuid) == [fixture.top, fixture.inA, fixture.inSub])
        let top = try #require(reread.entry(fixture.top))
        #expect(top.binaries.map(\.key) == ["a.txt", "b.bin"])
        #expect(top.binaries.map { reread.binaries[$0.ref].content } == [[1, 2, 3], [4, 5]])
        #expect(top.history.count == 1)
        #expect(top.history.first?.binaries.map { reread.binaries[$0.ref].content } == [[4, 5]])
        #expect(top.customIconUUID.flatMap { icon in reread.meta.customIcons.first { $0.uuid == icon }?.data } == [9, 9, 9])
        #expect(reread.entry(fixture.inA)?.customIconUUID.flatMap { icon in
            reread.meta.customIcons.first { $0.uuid == icon }?.data } == [7, 7])
    }

    @Test("A wrong key for the source: refused before anything is imported", arguments: Protection.allCases)
    func wrongKey(protection: Protection) throws {
        let keyFile = try Self.keyFile()
        let file = try KDBXDatabase.save(DatabaseImportTests.source().database, key: protection.key(keyFile), options: .tests())
        #expect(throws: KDBXError.wrongKeyOrCorrupted) {
            try KDBXDatabase.open(file, key: protection.wrongKey(keyFile), options: .tests())
        }
    }
}

extension ImportOptions {
    /// The same options with another destination.
    func with(destination: ImportDestination) -> ImportOptions {
        var options = self
        options.destination = destination
        return options
    }
}
