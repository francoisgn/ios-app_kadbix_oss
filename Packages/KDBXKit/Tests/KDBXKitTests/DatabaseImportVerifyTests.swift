// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit
import Testing

/// Verifying an import on the re-read vault (#240, epic #239 decision 5).
@Suite("Import verification")
struct DatabaseImportVerifyTests {
    static let now = DatabaseEditTests.now

    static func reread(_ database: Database) throws -> Database {
        let key = try KDBXSaveTests.key()
        return try KDBXDatabase.open(KDBXDatabase.save(database, key: key, options: .tests()), key: key, options: .tests())
    }

    @Test("Every mode: saved, re-read, every imported entry verified", arguments: [
        ImportDestination.dedicatedGroup(name: "Import"), .rootKeepingFolders, .rootFlat
    ])
    func verified(destination: ImportDestination) throws {
        let source = try DatabaseImportTests.source()
        var target = try DatabaseImportTests.target()
        let result = try target.database.importEntries(from: source.database, options: .init(destination: destination), now: Self.now)
        try #require(result.entries.count >= 3)
        let verification = try Self.reread(target.database).verifyImport(result)
        #expect(verification.items.map(\.sourceUUID) == [source.top, source.inA, source.inSub])
        #expect(verification.items.allSatisfy { $0.check == .verified })
        #expect(verification.isFullyVerified)
    }

    @Test("Keep both: an entry imported under a new UUID is verified against its source")
    func verifiedWithNewUUID() throws {
        var source = try DatabaseImportTests.source()
        var target = try DatabaseImportTests.target()
        source.database.root.groups[0].entries[0].uuid = target.entryB
        let result = try target.database.importEntries(from: source.database, options: DatabaseImportTests.options, now: Self.now)
        try #require(result.entries.count >= 3)
        #expect(result.entries[1].uuid != target.entryB)
        #expect(try Self.reread(target.database).verifyImport(result).isFullyVerified)
    }

    @Test("A field altered after the import is a mismatch naming its family; a removed entry is missing")
    func mismatch() throws {
        let source = try DatabaseImportTests.source()
        var target = try DatabaseImportTests.target()
        let result = try target.database.importEntries(from: source.database, options: DatabaseImportTests.options, now: Self.now)
        try #require(result.entries.count >= 3)
        var reread = try Self.reread(target.database)
        var top = try #require(reread.entry(result.entries[0].uuid))
        top.fields[1].value = .secret("tampered")
        top.binaries.removeLast()
        reread.replaceForTest(top)
        reread.meta.recycleBinEnabled = false
        try reread.deleteEntry(result.entries[2].uuid, recycleBinName: "Bin", now: Self.now)
        let verification = reread.verifyImport(result)
        #expect(verification.items.map(\.check) == [.mismatch([.strings, .attachments]), .verified, .missing])
        #expect(!verification.isFullyVerified)
    }

    @Test("Flat records: the mapped fields are verified; an altered value is a strings mismatch")
    func flat() throws {
        var target = try DatabaseImportTests.target()
        let records = [
            FlatRecord(fields: [EntryField(key: "Title", value: .plain("one")), EntryField(key: "Password", value: .secret("p1"))]),
            FlatRecord(groupPath: ["Web"], fields: [EntryField(key: "Title", value: .plain("two")),
                                                    EntryField(key: "Note line", value: .plain("x"))])
        ]
        let result = try target.database.importRecords(records, options: DatabaseImportTests.options, now: Self.now)
        try #require(result.entries.count >= 2)
        var reread = try Self.reread(target.database)
        #expect(reread.verifyImport(result).isFullyVerified)
        var two = try #require(reread.entry(result.entries[1].uuid))
        two.fields[1].value = .plain("y")
        reread.replaceForTest(two)
        #expect(reread.verifyImport(result).items.map(\.check) == [.verified, .mismatch([.strings])])
    }

    @Test("Retry (#185, 2026-12-19): failed copies are removed for good, then only those entries are imported again")
    func removeAndRetry() throws {
        let source = try DatabaseImportTests.source()
        var target = try DatabaseImportTests.target()
        let result = try target.database.importEntries(from: source.database, options: DatabaseImportTests.options, now: Self.now)
        try #require(result.entries.count >= 3)
        var reread = try Self.reread(target.database)
        var top = try #require(reread.entry(result.entries[0].uuid))
        top.fields[1].value = .secret("tampered")
        reread.replaceForTest(top)
        let verification = reread.verifyImport(result)
        try #require(verification.failedSourceUUIDs == [source.top])
        let entriesBefore = reread.root.groups.count
        let toRetry = reread.removeFailedImports(verification, now: Self.now)
        #expect(toRetry == [source.top])
        #expect(reread.firstEntry(result.entries[0].uuid) == nil)
        #expect(reread.deletedObjects.map(\.uuid) == [result.entries[0].uuid])
        #expect(reread.firstEntry(result.entries[1].uuid) != nil)

        let retry = try reread.importEntries(
            from: source.database,
            options: .init(destination: .group(result.group), onlySourceEntries: Set(toRetry)), now: Self.now)
        #expect(retry.group == result.group)
        #expect(retry.entries.map(\.sourceUUID) == [source.top])
        // The removed copy's UUID was logged as deleted: the retry gives a new one. No group was added.
        #expect(retry.entries[0].uuid != result.entries[0].uuid)
        #expect(reread.root.groups.count == entriesBefore)
        #expect(DatabaseImportTests.titles(reread.group(result.group)) == ["top"])
        #expect(reread.group(result.group)?.groups.map(\.name) == ["A"])
        #expect(try Self.reread(reread).verifyImport(retry).isFullyVerified)
        #expect(throws: DatabaseImportError.unknownGroup(source.bin)) {
            try reread.importEntries(from: source.database, options: .init(destination: .group(source.bin)), now: Self.now)
        }
    }

    @Test("Retry (import.retry_uuid, 2026-12-19): a copy found missing is retried under a new UUID too")
    func retryMissingGetsNewUUID() throws {
        let source = try DatabaseImportTests.source()
        var target = try DatabaseImportTests.target()
        let result = try target.database.importEntries(from: source.database, options: DatabaseImportTests.options, now: Self.now)
        try #require(result.entries.first?.uuid == source.top)
        var reread = try Self.reread(target.database)
        let location = try #require(TreeIndex(reread.root).entryLocation(source.top))
        _ = Database.modify(&reread.root, path: location.group[...]) { $0.entries.remove(at: location.index) }
        let verification = reread.verifyImport(result)
        try #require(verification.items.first?.check == .missing)
        let toRetry = reread.removeFailedImports(verification, now: Self.now)

        let retry = try reread.importEntries(
            from: source.database,
            options: .init(destination: .group(result.group), onlySourceEntries: Set(toRetry)), now: Self.now)
        #expect(retry.entries.map(\.sourceUUID) == [source.top])
        #expect(retry.entries[0].uuid != source.top)
        #expect(try Self.reread(reread).verifyImport(retry).isFullyVerified)
    }
}
