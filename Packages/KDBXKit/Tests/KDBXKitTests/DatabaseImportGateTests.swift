// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit
import Testing

/// The gate the app reads before offering to delete the source (#245, owner decision import.source_deletion_scope):
/// only when the whole source was imported and verified, across a first run and its retries.
@Suite("Import source deletion gate")
struct DatabaseImportGateTests {
    static let now = DatabaseEditTests.now
    static let reread = DatabaseImportVerifyTests.reread

    /// Imports `source` into `target` with `options`, saves, re-reads and verifies.
    static func run(
        _ source: Database, into target: inout Database, options: ImportOptions = DatabaseImportTests.options
    ) throws -> (ImportResult, ImportVerification) {
        let result = try target.importEntries(from: source, options: options, now: now)
        target = try reread(target)
        return (result, target.verifyImport(result))
    }

    @Test("Every source entry imported and verified: deletion may be offered (recycle bin aside)")
    func wholeSource() throws {
        let source = try DatabaseImportTests.source()
        var target = try DatabaseImportTests.target().database
        let (result, verification) = try Self.run(source.database, into: &target)
        #expect(result.recycleBinEntries == [source.binned])
        #expect(ImportSourceDeletionGate(result, verification).allowsSourceDeletion)
    }

    @Test("An entry skipped under .ask: no deletion, though the run itself is fully verified")
    func skipped() throws {
        var source = try DatabaseImportTests.source()
        var target = try DatabaseImportTests.target()
        source.database.root.groups[0].entries[0].uuid = target.entryB
        let options = ImportOptions(destination: .dedicatedGroup(name: "Import"), uuidPolicy: .ask,
                                    resolutions: [target.entryB: .skip])
        let (result, verification) = try Self.run(source.database, into: &target.database, options: options)
        try #require(result.skipped == [target.entryB])
        #expect(verification.isFullyVerified)
        #expect(!ImportSourceDeletionGate(result, verification).allowsSourceDeletion)
    }

    @Test("A filtered import (onlySourceEntries, some entries not chosen): no deletion")
    func filtered() throws {
        let source = try DatabaseImportTests.source()
        var target = try DatabaseImportTests.target().database
        let options = ImportOptions(destination: .dedicatedGroup(name: "Import"), onlySourceEntries: [source.top, source.inA])
        let (result, verification) = try Self.run(source.database, into: &target, options: options)
        try #require(result.entries.count == 2)
        #expect(verification.isFullyVerified)
        #expect(!ImportSourceDeletionGate(result, verification).allowsSourceDeletion)
    }

    @Test("Nothing imported (no records, or only recycle bin entries): no deletion")
    func nothingImported() throws {
        var target = try DatabaseImportTests.target().database
        let none = try target.importRecords([], options: DatabaseImportTests.options, now: Self.now)
        let noneVerification = target.verifyImport(none)
        #expect(noneVerification.isFullyVerified)
        #expect(!ImportSourceDeletionGate(none, noneVerification).allowsSourceDeletion)

        var source = try DatabaseImportTests.source()
        source.database.root.entries = []
        source.database.root.groups.removeFirst()
        let (result, verification) = try Self.run(source.database, into: &target)
        try #require(result.entries.isEmpty && result.recycleBinEntries == [source.binned])
        #expect(!ImportSourceDeletionGate(result, verification).allowsSourceDeletion)
    }

    @Test("A failed entry blocks deletion; the retry that verifies it opens it for the whole import")
    func retryCompletes() throws {
        let source = try DatabaseImportTests.source()
        var target = try DatabaseImportTests.target().database
        let result = try target.importEntries(from: source.database, options: DatabaseImportTests.options, now: Self.now)
        var reread = try Self.reread(target)
        var top = try #require(reread.entry(result.entries[0].uuid))
        top.fields[1].value = .secret("tampered")
        reread.replaceForTest(top)
        let verification = reread.verifyImport(result)
        var gate = ImportSourceDeletionGate(result, verification)
        #expect(!gate.allowsSourceDeletion)

        let toRetry = reread.removeFailedImports(verification, now: Self.now)
        let options = ImportOptions(destination: .group(result.group), onlySourceEntries: Set(toRetry))
        let (retry, retryVerification) = try Self.run(source.database, into: &reread, options: options)
        try #require(retry.entries.map(\.sourceUUID) == [source.top])
        gate.addRetry(retry, retryVerification)
        #expect(gate.allowsSourceDeletion)
    }

    @Test("A retry that fails again keeps deletion closed")
    func retryFailsAgain() throws {
        let source = try DatabaseImportTests.source()
        var target = try DatabaseImportTests.target().database
        let (result, _) = try Self.run(source.database, into: &target)
        let failed = ImportVerification(items: [ImportVerification.Item(
            sourceUUID: source.top, uuid: result.entries[0].uuid, check: .missing)] + target.verifyImport(result).items.dropFirst(),
            imported: result.entries)
        var gate = ImportSourceDeletionGate(result, failed)
        let options = ImportOptions(destination: .group(result.group), onlySourceEntries: [source.top])
        let retry = try target.importEntries(from: source.database, options: options, now: Self.now)
        let retryVerification = ImportVerification(items: [ImportVerification.Item(
            sourceUUID: source.top, uuid: retry.entries[0].uuid, check: .mismatch([.strings]))], imported: retry.entries)
        gate.addRetry(retry, retryVerification)
        #expect(!gate.allowsSourceDeletion)
    }

    @Test("Flat records: a retry of the failed record, mapped to its index in the first run, opens deletion")
    func flatRetry() throws {
        var target = try DatabaseImportTests.target().database
        let records = [
            FlatRecord(fields: [EntryField(key: "Title", value: .plain("one"))]),
            FlatRecord(fields: [EntryField(key: "Title", value: .plain("two"))])
        ]
        let result = try target.importRecords(records, options: DatabaseImportTests.options, now: Self.now)
        var reread = try Self.reread(target)
        var two = try #require(reread.entry(result.entries[1].uuid))
        two.fields[0].value = .plain("altered")
        reread.replaceForTest(two)
        let verification = reread.verifyImport(result)
        var gate = ImportSourceDeletionGate(result, verification)
        #expect(!gate.allowsSourceDeletion)

        reread.removeFailedImports(verification, now: Self.now)
        let retry = try reread.importRecords([records[1]], options: .init(destination: .group(result.group)), now: Self.now)
        reread = try Self.reread(reread)
        let retryVerification = reread.verifyImport(retry)
        try #require(retryVerification.isFullyVerified)
        var unmapped = gate
        unmapped.addRetry(retry, retryVerification)
        #expect(!unmapped.allowsSourceDeletion)
        gate.addRetry(retry, retryVerification, recordIndices: [1])
        #expect(gate.allowsSourceDeletion)
    }

    @Test("Fails closed: a retry of another source, a verification of another run, a bad record mapping")
    func failsClosed() throws {
        let source = try DatabaseImportTests.source()
        var target = try DatabaseImportTests.target().database
        let (result, verification) = try Self.run(source.database, into: &target)
        let other = try DatabaseImportTests.source()
        let (otherResult, otherVerification) = try Self.run(other.database, into: &target)

        #expect(!ImportSourceDeletionGate(result, otherVerification).allowsSourceDeletion)
        var foreign = ImportSourceDeletionGate(result, verification)
        foreign.addRetry(otherResult, otherVerification)
        #expect(!foreign.allowsSourceDeletion)
        var mismatched = ImportSourceDeletionGate(result, verification)
        mismatched.addRetry(result, otherVerification)
        #expect(!mismatched.allowsSourceDeletion)

        let records = [FlatRecord(fields: [EntryField(key: "Title", value: .plain("one"))])]
        let flat = try target.importRecords(records, options: DatabaseImportTests.options, now: Self.now)
        target = try Self.reread(target)
        let flatVerification = target.verifyImport(flat)
        for indices in [[1], [0, 0], [-1]] {
            var gate = ImportSourceDeletionGate(flat, flatVerification)
            gate.addRetry(flat, flatVerification, recordIndices: indices)
            #expect(!gate.allowsSourceDeletion, "record indices \(indices)")
        }
        var kdbxMapped = ImportSourceDeletionGate(result, verification)
        kdbxMapped.addRetry(result, verification, recordIndices: [0, 1, 2])
        #expect(!kdbxMapped.allowsSourceDeletion)
    }

    @Test("A UUID repeated in the source (G4): one failed copy keeps deletion closed")
    func repeatedSourceUUID() throws {
        var source = try DatabaseImportTests.source()
        source.database.root.groups[0].groups[0].entries[0].uuid = source.inA
        var target = try DatabaseImportTests.target().database
        let result = try target.importEntries(from: source.database, options: DatabaseImportTests.options, now: Self.now)
        try #require(result.entries.map(\.sourceUUID) == [source.top, source.inA, source.inA])
        var reread = try Self.reread(target)
        var copy = try #require(reread.entry(result.entries[2].uuid))
        copy.fields[1].value = .secret("tampered")
        reread.replaceForTest(copy)
        let verification = reread.verifyImport(result)
        try #require(verification.items.map(\.check) == [.verified, .verified, .mismatch([.strings])])
        #expect(!ImportSourceDeletionGate(result, verification).allowsSourceDeletion)
    }
}
