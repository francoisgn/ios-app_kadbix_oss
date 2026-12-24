// SPDX-License-Identifier: MPL-2.0
import Foundation

// What an import would bring, for the app to show before it (#252). Same walk as the import (`ImportSourceTree`), so the
// same rules: KDBX-NOTES G29.

/// What importing a whole source would bring, as numbers.
public struct ImportPreview: Sendable, Equatable {
    /// The entries to import: every one outside the source's recycle bin.
    public let entries: Int
    /// The source's groups outside its recycle bin, its top group aside.
    public let groups: Int
    /// How many identifiers of those entries the vault already has (`Database.importConflicts`).
    public let conflicts: Int
    /// The entries of the source's recycle bin, which an import leaves out.
    public let recycleBinEntries: Int
}

extension Database {
    /// What `importEntries` would bring from the whole of `source`; this vault is not changed.
    public func importPreview(of source: Database) -> ImportPreview {
        let tree = ImportSourceTree(source, only: nil)
        return ImportPreview(
            entries: tree.sourceEntries.count, groups: tree.nodes.count - 1, conflicts: importConflicts(from: source).count,
            recycleBinEntries: tree.binEntries.count)
    }
}
