// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit
import Testing

/// The failed imports the gate tests retry.
extension DatabaseImportGateTests {
    /// A KDBX import whose entry "top" failed verification (tampered on the re-read vault).
    struct FailedKDBX {
        let source: DatabaseImportTests.Source
        var vault: Database
        let result: ImportResult
        let verification: ImportVerification
    }

    static func failedKDBX() throws -> FailedKDBX {
        let source = try DatabaseImportTests.source()
        var target = try DatabaseImportTests.target().database
        let result = try target.importEntries(from: source.database, options: DatabaseImportTests.options, now: now)
        var vault = try reread(target)
        var top = try #require(vault.entry(result.entries[0].uuid))
        top.fields[1].value = .secret("tampered")
        vault.replaceForTest(top)
        return FailedKDBX(source: source, vault: vault, result: result, verification: vault.verifyImport(result))
    }

    /// Removes the failed copies and retries them from `source` (default: the first run's), saved and verified.
    static func retry(
        _ failed: inout FailedKDBX, from source: Database? = nil
    ) throws -> (ImportResult, ImportVerification) {
        let toRetry = failed.vault.removeFailedImports(failed.verification, now: now)
        let options = ImportOptions(destination: .group(failed.result.group), onlySourceEntries: Set(toRetry))
        return try run(source ?? failed.source.database, into: &failed.vault, options: options)
    }

    /// A flat import of "one", "two" whose record 1 failed verification, its copy removed.
    struct FailedFlat {
        let records: [FlatRecord]
        var vault: Database
        let result: ImportResult
        let verification: ImportVerification
    }

    static func failedFlat() throws -> FailedFlat {
        var target = try DatabaseImportTests.target().database
        let records = [
            FlatRecord(fields: [EntryField(key: "Title", value: .plain("one"))]),
            FlatRecord(fields: [EntryField(key: "Title", value: .plain("two"))])
        ]
        let result = try target.importRecords(records, options: DatabaseImportTests.options, now: now)
        var vault = try reread(target)
        var two = try #require(vault.entry(result.entries[1].uuid))
        two.fields[0].value = .plain("altered")
        vault.replaceForTest(two)
        let verification = vault.verifyImport(result)
        vault.removeFailedImports(verification, now: now)
        return FailedFlat(records: records, vault: vault, result: result, verification: verification)
    }

    /// Imports `records` into a scratch copy of the vault, verified there: a retry for a guard to reject.
    static func flatRun(_ records: [FlatRecord], into vault: Database, group: UUID) throws -> (ImportResult, ImportVerification) {
        var scratch = vault
        let result = try scratch.importRecords(records, options: .init(destination: .group(group)), now: now)
        return (result, scratch.verifyImport(result))
    }
}
