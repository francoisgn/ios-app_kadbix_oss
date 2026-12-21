// SPDX-License-Identifier: MPL-2.0
import Foundation

// Verifying an import on the re-read vault (#240, epic #239 decision 5): each imported entry's canonical digest, UUID
// left out (an import may give a new one), against the source's (`EntryDigest`); a flat record's mapped fields
// against `flatDigest`.

/// The verification of one imported entry.
public enum ImportCheck: Sendable, Equatable {
    /// The vault holds the entry as the source had it.
    case verified
    /// The entry is in the vault, but these families differ from the source.
    case mismatch([EntryDigestFamily])
    /// No entry with the imported UUID in the vault.
    case missing
}

/// The verification of a whole import.
public struct ImportVerification: Sendable {
    /// One imported entry's verification.
    public struct Item: Sendable, Equatable {
        /// The entry's UUID in the source.
        public let sourceUUID: UUID
        /// The entry's UUID in the vault.
        public let uuid: UUID
        /// The outcome.
        public let check: ImportCheck
    }

    /// Per imported entry, in import order.
    public let items: [Item]
    /// What each item was checked against, in the same order: `removeFailedImports` checks again before removing.
    let imported: [ImportedEntry]

    /// True when every entry this run imported is verified: the outcome of one run. Not the gate for offering to delete
    /// the source (`ImportSourceDeletionGate`): it is true too when the run skipped entries (`ImportResult.skipped`),
    /// imported a subset (`onlySourceEntries`) or imported nothing.
    public var isFullyVerified: Bool { items.allSatisfy { $0.check == .verified } }
}

extension ImportVerification {
    /// The source UUIDs of the entries that failed (mismatch or missing), in import order. A retry imports again what
    /// `removeFailedImports` returns (`ImportOptions.onlySourceEntries`), which leaves out a copy repaired since.
    public var failedSourceUUIDs: [UUID] { items.filter { $0.check != .verified }.map(\.sourceUUID) }
}

extension Database {
    /// Verifies `result` on this database, the vault read back after the import was saved (ADR 0004).
    public func verifyImport(_ result: ImportResult) -> ImportVerification {
        ImportVerification(items: result.entries.map { imported in
            ImportVerification.Item(sourceUUID: imported.sourceUUID, uuid: imported.uuid, check: importCheck(imported))
        }, imported: result.entries)
    }

    /// The verification of one imported entry on this database.
    func importCheck(_ imported: ImportedEntry) -> ImportCheck {
        guard let entry = firstEntry(imported.uuid) else { return .missing }
        if let flat = imported.flat {
            return Self.flatDigest(of: entry.fields, keys: flat.keys) == flat.digest ? .verified : .mismatch([.strings])
        }
        guard let expected = imported.expected else { return .missing }
        let differences = digest(of: entry, includingUUID: false).differences(from: expected)
        return differences.isEmpty ? .verified : .mismatch(differences)
    }

    /// Removes for good the vault's copies of the entries `verification` found mismatched (owner decision of
    /// 2026-12-19 on #185: the source keeps them, the user may retry), logged in `DeletedObjects` and their attachments
    /// released, as a permanent delete is (LOT-014). Each copy is checked again first: one that verifies now (repaired
    /// since) stays and is not retried; a copy gone since, or missing at verification, removes nothing and is retried,
    /// even if another entry took its UUID since a missing verification. Known limit: an entry that took the UUID of a
    /// mismatched copy deleted in between is removed (random UUIDs make it unlikely). Found anywhere in the tree, below
    /// a group whose UUID repeats too (G4). Returns the source UUIDs to retry.
    @discardableResult
    public mutating func removeFailedImports(_ verification: ImportVerification, now: KDBXTimestamp) -> [UUID] {
        var removed: [Entry] = []
        var retry: [UUID] = []
        for (item, imported) in zip(verification.items, verification.imported) where item.check != .verified {
            // Decided on the vault as it is now: verified stays and is not retried; gone is retried; still mismatched
            // is removed and retried, unless the copy was missing at verification (the object there is not ours).
            switch importCheck(imported) {
            case .verified:
                continue
            case .missing:
                retry.append(item.sourceUUID)
            case .mismatch:
                retry.append(item.sourceUUID)
                guard item.check != .missing, let location = firstEntryLocation(item.uuid) else { continue }
                removed.append(Self.modify(&root, path: location.group[...]) { $0.entries.remove(at: location.index) })
            }
        }
        logDeleted([], entries: removed, now: now)
        return retry
    }

    /// The path of the group holding the first entry with this UUID in document order (as `firstEntry`), and its index
    /// there; below a repeated group too, which `TreeIndex` skips.
    private func firstEntryLocation(_ uuid: UUID) -> (group: [Int], index: Int)? {
        var pending: [(group: Group, path: [Int])] = [(root, [])]
        while let (group, path) = pending.popLast() {
            if let index = group.entries.firstIndex(where: { $0.uuid == uuid }) { return (path, index) }
            pending += group.groups.indices.reversed().map { (group.groups[$0], path + [$0]) }
        }
        return nil
    }
}
