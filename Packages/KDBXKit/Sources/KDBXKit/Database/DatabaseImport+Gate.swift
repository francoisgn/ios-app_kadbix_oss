// SPDX-License-Identifier: MPL-2.0
import Foundation

// The gate before offering to delete the source of an import (#245): owner decision import.source_deletion_scope
// (docs/DECISIONS.md, 2026-12-19) offers it only when the whole source was imported and verified; a partial import
// (an entry skipped, failed or not chosen) never offers it. The source's recycle bin is outside the source counted
// here (G29): the offer states how many entries it holds (import.source_recycle_bin_count, `recycleBinEntries`).

/// One entry of a whole source: a KDBX entry by its source UUID, a flat record by its index in the first run.
enum ImportSourceKey: Hashable, Sendable {
    case entry(UUID)
    case record(Int)
}

/// Whether the app may offer to delete an import's source: true only when every entry of the source (its recycle bin
/// aside) is verified in the vault, across the first run and its retries. Built from the first run, fed with each
/// retry in order. It fails closed: a verification of another run, a retry of another source, or a flat retry whose
/// records are not mapped to the first run's makes it false for good. Unlike `ImportVerification.isFullyVerified`
/// (one run, the entries it imported), it is false when an entry was skipped, not chosen (`onlySourceEntries`), or
/// when the source has no entry to import.
public struct ImportSourceDeletionGate: Sendable {
    /// The whole source of the first run, in document order (a UUID repeated in the source appears as often, G4).
    private let source: [ImportSourceKey]
    /// How many entries of the source carry each key.
    private let required: [ImportSourceKey: Int]
    /// The keys whose entries were all verified in the latest run that imported them.
    private var verified: Set<ImportSourceKey> = []
    /// False once a run did not fit the first one.
    private var consistent: Bool

    /// The gate after the first run: `result` and its verification on the re-read vault.
    public init(_ result: ImportResult, _ verification: ImportVerification) {
        source = result.sourceKeys
        required = result.sourceKeys.reduce(into: [:]) { $0[$1, default: 0] += 1 }
        consistent = true
        record(result, verification, keys: result.entries.map(\.key))
    }

    /// True when every source entry is verified in the vault: the app may offer to delete the source.
    public var allowsSourceDeletion: Bool { consistent && !required.isEmpty && verified.count == required.count }

    /// Adds a retry of a KDBX source (`ImportOptions.onlySourceEntries`, the same source as the first run). A flat
    /// retry goes through `addRetry(_:_:recordIndices:)`.
    public mutating func addRetry(_ result: ImportResult, _ verification: ImportVerification) {
        guard result.sourceKeys == source, !source.contains(where: \.isRecord) else { return consistent = false }
        record(result, verification, keys: result.entries.map(\.key))
    }

    /// Adds a retry of flat records: `recordIndices[i]` is the index, in the first run's records, of the retry's
    /// record `i`.
    public mutating func addRetry(_ result: ImportResult, _ verification: ImportVerification, recordIndices: [Int]) {
        let firstCount = source.count
        guard source.allSatisfy(\.isRecord), result.sourceKeys.allSatisfy(\.isRecord),
              result.sourceKeys.count == recordIndices.count, Set(recordIndices).count == recordIndices.count,
              recordIndices.allSatisfy({ (0..<firstCount).contains($0) })
        else { return consistent = false }
        let keys = result.entries.map { imported -> ImportSourceKey in
            guard case .record(let index) = imported.key, recordIndices.indices.contains(index) else { return imported.key }
            return .record(recordIndices[index])
        }
        record(result, verification, keys: keys)
    }

    /// A key is verified when the run imported as many entries with it as the source holds and verified them all;
    /// otherwise, imported in this run, it is not (any more).
    private mutating func record(_ result: ImportResult, _ verification: ImportVerification, keys: [ImportSourceKey]) {
        guard Self.belongs(verification, to: result), keys.allSatisfy({ required[$0] != nil }) else {
            return consistent = false
        }
        var outcome: [ImportSourceKey: (count: Int, allVerified: Bool)] = [:]
        for (key, item) in zip(keys, verification.items) {
            let previous = outcome[key] ?? (0, true)
            outcome[key] = (previous.count + 1, previous.allVerified && item.check == .verified)
        }
        for (key, run) in outcome {
            if run.allVerified && run.count == required[key] {
                verified.insert(key)
            } else {
                verified.remove(key)
            }
        }
    }

    /// True when `verification` checked exactly `result`'s imported entries, in order.
    private static func belongs(_ verification: ImportVerification, to result: ImportResult) -> Bool {
        verification.items.count == result.entries.count
            && zip(verification.items, result.entries).allSatisfy { item, imported in
                item.uuid == imported.uuid && item.sourceUUID == imported.sourceUUID
            }
    }
}

private extension ImportSourceKey {
    var isRecord: Bool {
        if case .record = self { return true }
        return false
    }
}

extension ImportedEntry {
    /// The source entry this one copies.
    var key: ImportSourceKey { recordIndex.map(ImportSourceKey.record) ?? .entry(sourceUUID) }
}
