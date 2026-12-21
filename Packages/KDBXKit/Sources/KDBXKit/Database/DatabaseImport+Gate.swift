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

/// One entry of a whole source and its content: the digest without UUID (KDBX) or the flat digest of the record's
/// fields. The content ties a retry to the first run: same UUID or index with another content is another entry.
struct ImportSourceItem: Hashable, Sendable {
    let key: ImportSourceKey
    let content: [UInt8]
}

/// Whether the app may offer to delete an import's source: true only when every entry of the source (its recycle bin
/// aside) is verified in the vault, across the first run and its retries. Built from the first run, fed with each
/// retry in order, each with its verification on the vault read back after the save (`Database.verifyImport`, ADR
/// 0004): the engine cannot tell a verification of the unsaved vault, and the gate knows only the verifications it is
/// given (a change to the vault after the last one is not seen). It fails closed for good on a run that does not fit:
/// a verification of another run, a retry of another source (UUIDs or contents), or a flat retry whose records do not
/// map to the first run's. Unlike `ImportVerification.isFullyVerified` (one run, the entries it imported), it is
/// false when an entry was skipped, not chosen (`onlySourceEntries`), or when the source has no entry to import.
public struct ImportSourceDeletionGate: Sendable {
    /// The whole source of the first run, in document order (a UUID repeated in the source appears as often, G4).
    private let source: [ImportSourceItem]
    /// The contents of the source entries that carry each key, sorted.
    private let required: [ImportSourceKey: [[UInt8]]]
    /// The keys whose entries were all imported and verified in the latest run that imported any of them.
    private var verified: Set<ImportSourceKey> = []
    /// False once a run did not fit the first one.
    private var consistent = true

    /// The gate after the first run: `result` and its verification on the re-read vault.
    public init(_ result: ImportResult, _ verification: ImportVerification) {
        source = result.sourceItems
        required = Self.contents(result.sourceItems)
        record(result, verification, keys: result.entries.map(\.key))
    }

    /// True when every source entry is verified in the vault: the app may offer to delete the source.
    public var allowsSourceDeletion: Bool { consistent && !required.isEmpty && verified.count == required.count }

    /// Adds a retry of the same whole source: a KDBX source with `ImportOptions.onlySourceEntries`, or every flat record
    /// passed again. A retry of some flat records goes through `addRetry(_:_:recordIndices:)`.
    public mutating func addRetry(_ result: ImportResult, _ verification: ImportVerification) {
        guard result.sourceItems == source else { return consistent = false }
        record(result, verification, keys: result.entries.map(\.key))
    }

    /// Adds a retry of some flat records: `recordIndices[i]` is the index, in the first run's records, of the retry's
    /// record `i`, which must have the same fields.
    public mutating func addRetry(_ result: ImportResult, _ verification: ImportVerification, recordIndices: [Int]) {
        guard result.sourceItems.count == recordIndices.count, Set(recordIndices).count == recordIndices.count,
              zip(result.sourceItems, recordIndices).allSatisfy({ item, index in
                  guard source.indices.contains(index), case .record = source[index].key else { return false }
                  return source[index].content == item.content
              })
        else { return consistent = false }
        let keys = result.entries.map { imported -> ImportSourceKey in
            guard case .record(let index) = imported.key, recordIndices.indices.contains(index) else { return imported.key }
            return .record(recordIndices[index])
        }
        record(result, verification, keys: keys)
    }

    /// A key is verified when the run imported every source entry with it (same contents, as many) and verified them
    /// all; otherwise, imported in this run, it is not (any more).
    private mutating func record(_ result: ImportResult, _ verification: ImportVerification, keys: [ImportSourceKey]) {
        guard Self.belongs(verification, to: result) else { return consistent = false }
        var allVerified: [ImportSourceKey: Bool] = [:]
        for (key, item) in zip(keys, verification.items) {
            allVerified[key] = (allVerified[key] ?? true) && item.check == .verified
        }
        let imported = Self.contents(zip(keys, result.entries).map { ImportSourceItem(key: $0, content: $1.content) })
        for (key, contents) in imported {
            if allVerified[key] == true && required[key] == contents {
                verified.insert(key)
            } else {
                verified.remove(key)
            }
        }
    }

    private static func contents(_ items: [ImportSourceItem]) -> [ImportSourceKey: [[UInt8]]] {
        items.reduce(into: [:]) { $0[$1.key, default: []].append($1.content) }
            .mapValues { $0.sorted { $0.lexicographicallyPrecedes($1) } }
    }

    /// True when `verification` checked exactly `result`'s imported entries, in order.
    private static func belongs(_ verification: ImportVerification, to result: ImportResult) -> Bool {
        verification.items.count == result.entries.count
            && zip(verification.items, result.entries).allSatisfy { item, imported in
                item.uuid == imported.uuid && item.sourceUUID == imported.sourceUUID
            }
    }
}

extension ImportedEntry {
    /// The source entry this one copies.
    var key: ImportSourceKey { recordIndex.map(ImportSourceKey.record) ?? .entry(sourceUUID) }
    /// The source entry's content, as `ImportSourceItem.content`.
    var content: [UInt8] { expected?.bytes ?? flat?.digest ?? [] }
}
