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
        #expect(ImportSourceDeletionGate(result, verification).allowsSourceDeletion(in: target))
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
        #expect(!ImportSourceDeletionGate(result, verification).isWholeSourceVerified)
    }

    @Test("A filtered import (onlySourceEntries, some entries not chosen): no deletion")
    func filtered() throws {
        let source = try DatabaseImportTests.source()
        var target = try DatabaseImportTests.target().database
        let options = ImportOptions(destination: .dedicatedGroup(name: "Import"), onlySourceEntries: [source.top, source.inA])
        let (result, verification) = try Self.run(source.database, into: &target, options: options)
        try #require(result.entries.count == 2)
        #expect(verification.isFullyVerified)
        #expect(!ImportSourceDeletionGate(result, verification).isWholeSourceVerified)
    }

    @Test("Nothing imported (no records, or only recycle bin entries): no deletion")
    func nothingImported() throws {
        var target = try DatabaseImportTests.target().database
        let none = try target.importRecords([], options: DatabaseImportTests.options, now: Self.now)
        let noneVerification = target.verifyImport(none)
        #expect(noneVerification.isFullyVerified)
        #expect(!ImportSourceDeletionGate(none, noneVerification).isWholeSourceVerified)

        var source = try DatabaseImportTests.source()
        source.database.root.entries = []
        source.database.root.groups.removeFirst()
        let (result, verification) = try Self.run(source.database, into: &target)
        try #require(result.entries.isEmpty && result.recycleBinEntries == [source.binned])
        #expect(!ImportSourceDeletionGate(result, verification).isWholeSourceVerified)
    }

    @Test("A failed entry blocks deletion; the retry that verifies it opens it for the whole import")
    func retryCompletes() throws {
        var failed = try Self.failedKDBX()
        var gate = ImportSourceDeletionGate(failed.result, failed.verification)
        #expect(!gate.isWholeSourceVerified)
        let (retry, verification) = try Self.retry(&failed)
        try #require(retry.entries.map(\.sourceUUID) == [failed.source.top])
        gate.addRetry(retry, verification)
        #expect(gate.allowsSourceDeletion(in: failed.vault))
    }

    @Test("A retry that fails again keeps deletion closed")
    func retryFailsAgain() throws {
        var failed = try Self.failedKDBX()
        var gate = ImportSourceDeletionGate(failed.result, failed.verification)
        let (retry, _) = try Self.retry(&failed)
        gate.addRetry(retry, ImportVerification(items: [ImportVerification.Item(
            sourceUUID: failed.source.top, uuid: retry.entries[0].uuid, check: .mismatch([.strings]))], imported: retry.entries))
        #expect(!gate.isWholeSourceVerified)
    }

    @Test("An entry verified, then imported again and failed: deletion closes again")
    func verifiedThenFailed() throws {
        let source = try DatabaseImportTests.source()
        var target = try DatabaseImportTests.target().database
        let (result, verification) = try Self.run(source.database, into: &target)
        var gate = ImportSourceDeletionGate(result, verification)
        try #require(gate.allowsSourceDeletion(in: target))
        let options = ImportOptions(destination: .group(result.group), onlySourceEntries: [source.top])
        let retry = try target.importEntries(from: source.database, options: options, now: Self.now)
        gate.addRetry(retry, ImportVerification(items: [ImportVerification.Item(
            sourceUUID: source.top, uuid: retry.entries[0].uuid, check: .missing)], imported: retry.entries))
        #expect(!gate.isWholeSourceVerified)
    }

    @Test("Flat records: a retry of the failed record, mapped to its index in the first run, opens deletion")
    func flatRetry() throws {
        var failed = try Self.failedFlat()
        var gate = ImportSourceDeletionGate(failed.result, failed.verification)
        #expect(!gate.isWholeSourceVerified)
        let retry = try failed.vault.importRecords([failed.records[1]], options: .init(destination: .group(failed.result.group)),
                                                   now: Self.now)
        failed.vault = try Self.reread(failed.vault)
        let verification = failed.vault.verifyImport(retry)
        try #require(verification.isFullyVerified)
        var unmapped = gate
        unmapped.addRetry(retry, verification)
        #expect(!unmapped.isWholeSourceVerified)
        gate.addRetry(retry, verification, recordIndices: [1])
        #expect(gate.allowsSourceDeletion(in: failed.vault))
    }

    @Test("Flat retry rejected for good (a valid retry after it stays closed)", arguments: [
        // Another record mapped to the failed one's index (#258 review finding 1).
        (retried: [0], indices: [1]),
        (retried: [1], indices: [5]),
        (retried: [1, 1], indices: [1, 1]),
        (retried: [1, 1], indices: [1])
    ])
    func flatRejected(retried: [Int], indices: [Int]) throws {
        var failed = try Self.failedFlat()
        var gate = ImportSourceDeletionGate(failed.result, failed.verification)
        let (bad, badVerification) = try Self.flatRun(retried.map { failed.records[$0] }, into: failed.vault, group: failed.result.group)
        try #require(badVerification.isFullyVerified)
        gate.addRetry(bad, badVerification, recordIndices: indices)
        #expect(!gate.isWholeSourceVerified)
        let retry = try failed.vault.importRecords([failed.records[1]], options: .init(destination: .group(failed.result.group)),
                                                   now: Self.now)
        gate.addRetry(retry, failed.vault.verifyImport(retry), recordIndices: [1])
        #expect(!gate.isWholeSourceVerified)
    }

    @Test("KDBX retry rejected for good: same UUIDs with another content (#258 review finding 2), or another source")
    func kdbxRetryOfAnotherSource() throws {
        for changed in [true, false] {
            var failed = try Self.failedKDBX()
            var gate = ImportSourceDeletionGate(failed.result, failed.verification)
            var other = try DatabaseImportTests.source().database
            if changed {
                other = failed.source.database
                other.root.entries[0].fields[1].value = .secret("another password")
            }
            var scratch = failed
            let (bad, badVerification) = try Self.retry(&scratch, from: other)
            try #require(badVerification.isFullyVerified)
            gate.addRetry(bad, badVerification)
            #expect(!gate.isWholeSourceVerified, "content changed: \(changed)")
            let (retry, verification) = try Self.retry(&failed)
            gate.addRetry(retry, verification)
            #expect(!gate.isWholeSourceVerified, "content changed: \(changed)")
        }
    }

    @Test("Fails closed for good: a verification of another run, a record mapping on a KDBX import")
    func failsClosed() throws {
        var failed = try Self.failedKDBX()
        let other = try DatabaseImportTests.source()
        var target = try DatabaseImportTests.target().database
        let (otherResult, otherVerification) = try Self.run(other.database, into: &target)
        #expect(!ImportSourceDeletionGate(otherResult, failed.verification).isWholeSourceVerified)

        var foreign = ImportSourceDeletionGate(failed.result, failed.verification)
        foreign.addRetry(failed.result, otherVerification)
        var mapped = ImportSourceDeletionGate(failed.result, failed.verification)
        mapped.addRetry(failed.result, failed.verification, recordIndices: [0, 1, 2])
        let (retry, verification) = try Self.retry(&failed)
        // A verification of the same source entries under another vault UUID, or of another source entry at the
        // same vault UUID (#258 re-check N2).
        let otherCopy = ImportSourceDeletionGate(failed.result, ImportVerification(
            items: failed.verification.items.map { .init(sourceUUID: $0.sourceUUID, uuid: UUID(), check: .verified) },
            imported: failed.result.entries))
        let otherEntry = ImportSourceDeletionGate(failed.result, ImportVerification(
            items: failed.verification.items.map { .init(sourceUUID: UUID(), uuid: $0.uuid, check: .verified) },
            imported: failed.result.entries))
        for var gate in [foreign, mapped, otherCopy, otherEntry] {
            #expect(!gate.isWholeSourceVerified)
            gate.addRetry(retry, verification)
            #expect(!gate.isWholeSourceVerified)
        }
    }

    @Test("A UUID repeated in the source (G4): one failed copy, or one copy not imported, keeps deletion closed")
    func repeatedSourceUUID() throws {
        var source = try DatabaseImportTests.source()
        source.database.root.groups[0].groups[0].entries[0].uuid = source.inA
        var target = try DatabaseImportTests.target().database
        let result = try target.importEntries(from: source.database, options: DatabaseImportTests.options, now: Self.now)
        try #require(result.entries.map(\.sourceUUID) == [source.top, source.inA, source.inA])
        let reread = try Self.reread(target)
        let allVerified = reread.verifyImport(result)
        try #require(allVerified.isFullyVerified)
        #expect(ImportSourceDeletionGate(result, allVerified).allowsSourceDeletion(in: reread))

        // The second copy left out of the run: every imported entry verified, yet not the whole source.
        let partial = ImportResult(group: result.group, entries: Array(result.entries.prefix(2)), skipped: [],
                                   recycleBinEntries: result.recycleBinEntries, sourceItems: result.sourceItems)
        let partialVerification = ImportVerification(items: Array(allVerified.items.prefix(2)), imported: partial.entries)
        #expect(!ImportSourceDeletionGate(partial, partialVerification).isWholeSourceVerified)

        // Either copy failed, the other verified (#258 re-check N1: every copy counts, not the last one).
        for (failedCopy, checks) in [(2, [ImportCheck.verified, .verified, .mismatch([.strings])]),
                                     (1, [.verified, .mismatch([.strings]), .verified])] {
            var vault = reread
            var copy = try #require(vault.entry(result.entries[failedCopy].uuid))
            copy.fields[1].value = .secret("tampered")
            vault.replaceForTest(copy)
            let verification = vault.verifyImport(result)
            try #require(verification.items.map(\.check) == checks)
            #expect(!ImportSourceDeletionGate(result, verification).isWholeSourceVerified, "failed copy \(failedCopy)")
            // Both copies verified, then either one changed in the final vault: every copy is checked again.
            #expect(!ImportSourceDeletionGate(result, allVerified).allowsSourceDeletion(in: vault), "changed copy \(failedCopy)")
        }
    }

    @Test("A verification of another import with the same UUIDs but other contents is rejected (#258 CodeRabbit)")
    func verificationBoundToContents() throws {
        let source = try DatabaseImportTests.source()
        var changed = source.database
        changed.root.entries[0].fields[1].value = .secret("another password")
        let base = try DatabaseImportTests.target().database
        var vaultA = base
        var vaultB = base
        let (resultA, _) = try Self.run(source.database, into: &vaultA)
        let (resultB, verificationB) = try Self.run(changed, into: &vaultB)
        try #require(resultA.entries.map(\.uuid) == resultB.entries.map(\.uuid))
        try #require(resultA.entries.map(\.sourceUUID) == resultB.entries.map(\.sourceUUID))
        try #require(verificationB.isFullyVerified)
        #expect(!ImportSourceDeletionGate(resultA, verificationB).isWholeSourceVerified)
    }

    @Test("Decided on the final vault: a copy verified in the first run, removed or changed later, closes it (#258 CodeRabbit)")
    func finalVault() throws {
        for removed in [true, false] {
            var failed = try Self.failedKDBX()
            var gate = ImportSourceDeletionGate(failed.result, failed.verification)
            // Between the runs: the first run's verified copy of "inA" is removed or changed.
            let inA = failed.result.entries[1].uuid
            if removed {
                let location = try #require(TreeIndex(failed.vault.root).entryLocation(inA))
                _ = Database.modify(&failed.vault.root, path: location.group[...]) { $0.entries.remove(at: location.index) }
            } else {
                var entry = try #require(failed.vault.entry(inA))
                entry.fields[1].value = .secret("changed between runs")
                failed.vault.replaceForTest(entry)
            }
            let (retry, verification) = try Self.retry(&failed)
            try #require(verification.isFullyVerified)
            gate.addRetry(retry, verification)
            #expect(gate.isWholeSourceVerified, "removed: \(removed)")
            #expect(!gate.allowsSourceDeletion(in: failed.vault), "removed: \(removed)")
        }
        // After the last verification: a change in the final vault closes it too.
        let source = try DatabaseImportTests.source()
        var target = try DatabaseImportTests.target().database
        let (result, verification) = try Self.run(source.database, into: &target)
        let gate = ImportSourceDeletionGate(result, verification)
        try #require(gate.allowsSourceDeletion(in: target))
        var top = try #require(target.entry(result.entries[0].uuid))
        top.fields[1].value = .secret("changed after")
        target.replaceForTest(top)
        #expect(!gate.allowsSourceDeletion(in: target))

        // A credited copy moved to the vault's recycle bin (#258 counter-check).
        let tree = try DatabaseImportTests.target()
        var restored = tree.database
        let (again, againVerification) = try Self.run(source.database, into: &restored)
        let againGate = ImportSourceDeletionGate(again, againVerification)
        try #require(againGate.allowsSourceDeletion(in: restored))
        // Deleting a vault entry of its own creates the bin; "inA" is then moved into it as it is (times kept, so it
        // still verifies, as after a move by another client).
        try restored.deleteEntry(tree.entryB, recycleBinName: "Bin", now: Self.now)
        let bin = try #require(restored.meta.recycleBinUUID)
        let location = try #require(TreeIndex(restored.root).entryLocation(again.entries[1].uuid))
        let moved = Database.modify(&restored.root, path: location.group[...]) { $0.entries.remove(at: location.index) }
        let binPath = try #require(TreeIndex(restored.root).groupPath(bin))
        Database.modify(&restored.root, path: binPath[...]) { $0.entries.append(moved) }
        try #require(restored.importCheck(again.entries[1]) == .verified)
        #expect(!againGate.allowsSourceDeletion(in: restored))
    }
}
