// SPDX-License-Identifier: MPL-2.0
import Foundation

// Custom icons and attachments (LOT-014 part 2, docs/lots/LOT-014-model-edits.md). Sources: XSD `Meta/CustomIcons`
// (`TCustomIcon`: UUID, Data, 4.1 Name and LastModificationTime), `CustomIconUUID`, `Binary` references into the pool
// (kdbx.html "Inner header", field 3); docs/specs/README.md §3: deleted icons are logged in DeletedObjects (4.1).
// Pool rules: KDBX-NOTES G6 (edits release, a save compacts its own copy). Walks are iterative: a tree can be 4 096
// levels deep (see `Database.modify`).
extension Database {
    // MARK: Custom icons

    /// The UUID of a custom icon with this image data: an existing one with the same data, or a new one appended to
    /// `Meta/CustomIcons`. Its `LastModificationTime` is set only in a 4.1 vault: in a 4.0 one it would make the next
    /// save write 4.1 (KDBX-NOTES G8).
    public mutating func addCustomIcon(_ data: [UInt8], now: KDBXTimestamp) -> UUID {
        if let existing = meta.customIcons.first(where: { $0.data == data }) { return existing.uuid }
        let timed = formatVersion >= FormatVersion(major: 4, minor: 1)
        let icon = CustomIcon(uuid: UUID(), data: data, lastModificationTime: timed ? now : nil)
        meta.customIcons.append(icon)
        return icon.uuid
    }

    /// Removes the custom icons no group, entry or history item uses and returns their UUIDs in `Meta/CustomIcons`
    /// order. Each is logged in `DeletedObjects` only in a 4.1 vault: logging a deleted icon is 4.1 (docs/specs/README.md
    /// §3), and a 4.0 file stays 4.0 (G8).
    @discardableResult
    public mutating func removeUnusedCustomIcons(now: KDBXTimestamp) -> [UUID] {
        var used = Set<UUID>()
        Self.forEachGroup(root) { group in
            if let icon = group.customIconUUID { used.insert(icon) }
            for entry in group.entries {
                for item in [entry] + entry.history {
                    if let icon = item.customIconUUID { used.insert(icon) }
                }
            }
        }
        let unused = meta.customIcons.map(\.uuid).filter { !used.contains($0) }
        guard !unused.isEmpty else { return [] }
        meta.customIcons.removeAll { !used.contains($0.uuid) }
        if formatVersion >= FormatVersion(major: 4, minor: 1) {
            deletedObjects += unused.map { DeletedObject(uuid: $0, deletionTime: now) }
        }
        return unused
    }

    // MARK: Attachments

    /// The pool index of a binary with this content and protection flag: an existing identical one (KDBX-NOTES G6) or
    /// a new one appended. An entry refers to it with `EntryBinary(key:ref:)`, then `update` saves the entry. The index
    /// stays valid across later edits: the pool is compacted only in a save's own copy.
    public mutating func attachmentReference(_ content: [UInt8], protectInMemory: Bool) -> Int {
        let flags: UInt8 = protectInMemory ? InnerBinary.protectFlag : 0
        if let existing = binaries.firstIndex(where: { $0.flags == flags && $0.content == content }) {
            // Handed out again: the caller holds it now, as it would a new one.
            releasedBinaries.remove(existing)
            return existing
        }
        binaries.append(InnerBinary(flags: flags, content: content))
        return binaries.count - 1
    }

    /// The pool references of these entries and of their history items.
    static func binaryRefs(_ entries: some Sequence<Entry>) -> Set<Int> {
        var refs = Set<Int>()
        for entry in entries {
            for item in [entry] + entry.history { refs.formUnion(item.binaries.map(\.ref)) }
        }
        return refs
    }

    /// Marks the pool binaries these references name as released by an edit: the next save drops each one that nothing
    /// refers to then (`compactPool`). Nothing moves in memory. A binary unreferenced when the file was read is never
    /// released, so it stays (KDBX-NOTES G6); a deleted attachment does not stay in the file.
    mutating func release(_ refs: Set<Int>) {
        releasedBinaries.formUnion(refs.filter { binaries.indices.contains($0) })
    }

    // MARK: Walks

    /// Calls `body` on every group of the tree, without recursion.
    static func forEachGroup(_ root: Group, _ body: (Group) -> Void) {
        var pending = [root]
        while let group = pending.popLast() {
            body(group)
            pending += group.groups
        }
    }
}
