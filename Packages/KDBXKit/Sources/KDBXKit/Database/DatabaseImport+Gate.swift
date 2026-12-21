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
/// 0004); the decision is taken on the final vault read back (`allowsSourceDeletion(in:)`), where every credited copy
/// is checked again, so a copy removed or changed between runs, or after the last verification, closes it. It fails
/// closed for good on a run that does not fit: a verification of another run (entries, UUIDs or expected contents), a
/// retry of another source (UUIDs or contents), or a flat retry whose records do not map to the first run's. Unlike
/// `ImportVerification.isFullyVerified` (one run, the entries it imported), it is false when an entry was skipped, not
/// chosen (`onlySourceEntries`), or when the source has no entry to import.
public struct ImportSourceDeletionGate: Sendable {
    /// The whole source of the first run, in document order (a UUID repeated in the source appears as often, G4).
    private let source: [ImportSourceItem]
    /// The contents of the source entries that carry each key, sorted.
    private let required: [ImportSourceKey: [[UInt8]]]
    /// The keys whose entries were all imported and verified in the latest run that imported any of them, with the
    /// vault copies of that run (checked again on the final vault).
    private var verified: [ImportSourceKey: [ImportedEntry]] = [:]
    /// False once a run did not fit the first one.
    private var consistent = true

    /// The gate after the first run: `result` and its verification on the re-read vault.
    public init(_ result: ImportResult, _ verification: ImportVerification) {
        source = result.sourceItems
        required = Self.contents(result.sourceItems)
        record(result, verification, keys: result.entries.map(\.key))
    }

    /// True when every source entry was verified by the runs given and every credited copy still verifies in
    /// `finalVault`, the vault read back after the last save (ADR 0004), outside its recycle bin (a binned copy is
    /// deleted, as the source's own bin is): the app may offer to delete the source.
    public func allowsSourceDeletion(in finalVault: Database) -> Bool {
        guard isWholeSourceVerified else { return false }
        let binned = finalVault.binnedEntryUUIDs
        return verified.values.joined().allSatisfy { !binned.contains($0.uuid) && finalVault.importCheck($0) == .verified }
    }

    /// True when every source entry was verified by the runs given, before the final check on the vault.
    var isWholeSourceVerified: Bool { consistent && !required.isEmpty && verified.count == required.count }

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
        var copies: [ImportSourceKey: [ImportedEntry]] = [:]
        for (key, (item, imported)) in zip(keys, zip(verification.items, result.entries)) {
            allVerified[key] = (allVerified[key] ?? true) && item.check == .verified
            copies[key, default: []].append(imported)
        }
        let imported = Self.contents(zip(keys, result.entries).map { ImportSourceItem(key: $0, content: $1.content) })
        for (key, contents) in imported {
            verified[key] = allVerified[key] == true && required[key] == contents ? copies[key] : nil
        }
    }

    private static func contents(_ items: [ImportSourceItem]) -> [ImportSourceKey: [[UInt8]]] {
        items.reduce(into: [:]) { $0[$1.key, default: []].append($1.content) }
            .mapValues { $0.sorted { $0.lexicographicallyPrecedes($1) } }
    }

    /// True when `verification` checked exactly `result`'s imported entries, in order, against the same expected
    /// contents: two KDBX imports of sources with the same UUIDs can give the same vault UUIDs (a flat import's UUIDs
    /// are new at each run). `verifyImport` builds each item from the entry it checked.
    private static func belongs(_ verification: ImportVerification, to result: ImportResult) -> Bool {
        verification.items.count == result.entries.count && verification.imported.count == result.entries.count
            && zip(verification.items, zip(verification.imported, result.entries)).allSatisfy { item, pair in
                item.uuid == pair.1.uuid && item.sourceUUID == pair.1.sourceUUID && pair.0.content == pair.1.content
            }
    }
}

extension Database {
    /// The UUIDs of the entries in the recycle bin, at any depth (G24).
    var binnedEntryUUIDs: Set<UUID> {
        guard let bin = binUUID(TreeIndex(root)), let group = group(bin) else { return [] }
        var uuids = Set<UUID>()
        Self.forEachGroup(group) { uuids.formUnion($0.entries.map(\.uuid)) }
        return uuids
    }
}

extension ImportedEntry {
    /// The source entry this one copies.
    var key: ImportSourceKey { recordIndex.map(ImportSourceKey.record) ?? .entry(sourceUUID) }
    /// The source entry's content, as `ImportSourceItem.content`.
    var content: [UInt8] { expected?.bytes ?? flat?.digest ?? [] }
}
