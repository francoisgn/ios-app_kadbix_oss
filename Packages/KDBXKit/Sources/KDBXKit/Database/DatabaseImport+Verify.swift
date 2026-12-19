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

    /// True when every imported entry is verified. Entries the import left in the source (`ImportResult.skipped`,
    /// `recycleBinEntries`) are not part of it: the caller says so before proposing to delete the source.
    public var isFullyVerified: Bool { items.allSatisfy { $0.check == .verified } }
}

extension ImportVerification {
    /// The source UUIDs of the entries that failed (mismatch or missing), in import order: what a retry imports again
    /// (`ImportOptions.onlySourceEntries`), after `removeFailedImports` took their copies out of the vault.
    public var failedSourceUUIDs: [UUID] { items.filter { $0.check != .verified }.map(\.sourceUUID) }
}

extension Database {
    /// Verifies `result` on this database, the vault read back after the import was saved (ADR 0004).
    public func verifyImport(_ result: ImportResult) -> ImportVerification {
        ImportVerification(items: result.entries.map { imported in
            ImportVerification.Item(sourceUUID: imported.sourceUUID, uuid: imported.uuid, check: check(imported))
        })
    }

    private func check(_ imported: ImportedEntry) -> ImportCheck {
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
    /// released, as a permanent delete is (LOT-014). Returns the source UUIDs to retry (`failedSourceUUIDs`).
    @discardableResult
    public mutating func removeFailedImports(_ verification: ImportVerification, now: KDBXTimestamp) -> [UUID] {
        var removed: [Entry] = []
        for item in verification.items where item.check != .verified {
            guard let location = TreeIndex(root).entryLocation(item.uuid) else { continue }
            removed.append(Self.modify(&root, path: location.group[...]) { $0.entries.remove(at: location.index) })
        }
        logDeleted([], entries: removed, now: now)
        return verification.failedSourceUUIDs
    }
}
