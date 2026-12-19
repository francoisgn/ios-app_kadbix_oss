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

    /// Removes the custom icons no group, entry or history item (at any depth) uses and returns their UUIDs in
    /// `Meta/CustomIcons` order, each once. Each is logged in `DeletedObjects` only when the next save writes 4.1
    /// (`writesKDBX41`): logging a deleted icon is 4.1 (docs/specs/README.md §3), and a 4.0 file stays 4.0 (G8).
    @discardableResult
    public mutating func removeUnusedCustomIcons(now: KDBXTimestamp) -> [UUID] {
        var used = Set<UUID>()
        Self.forEachGroup(root) { group in
            if let icon = group.customIconUUID { used.insert(icon) }
            Self.forEachItem(group.entries) { item in
                if let icon = item.customIconUUID { used.insert(icon) }
            }
        }
        // Once each: a malformed file can hold one UUID twice in `Meta/CustomIcons` (#196).
        let unused = Self.firstOccurrences(meta.customIcons.map(\.uuid).filter { !used.contains($0) })
        guard !unused.isEmpty else { return [] }
        meta.customIcons.removeAll { !used.contains($0.uuid) }
        if writesKDBX41 {
            deletedObjects += unused.map { DeletedObject(uuid: $0, deletionTime: now) }
        }
        return unused
    }

    // MARK: Attachments

    /// The pool index of a binary with this content and protection flag: an existing identical one (KDBX-NOTES G6) or
    /// a new one appended. An entry refers to it with `EntryBinary(key:ref:)`, then `update` saves the entry. The index
    /// stays valid across later edits: the pool is compacted only in a save's own copy.
    /// A new binary counts as released until something refers to it: a save drops it if nothing was attached
    /// (`compactPool`). An existing one keeps its state: released stays released, one read unreferenced stays (G6).
    /// A dangling reference read from the file is not renumbered: the appended binary may make it valid (G25).
    public mutating func attachmentReference(_ content: [UInt8], protectInMemory: Bool) -> Int {
        attachmentReference(content, flags: protectInMemory ? InnerBinary.protectFlag : 0)
    }

    /// `attachmentReference(_:protectInMemory:)` with the whole flag byte: an import keeps a source binary's unknown
    /// bits, and identical flags are part of a shared binary's identity (G6).
    mutating func attachmentReference(_ content: [UInt8], flags: UInt8) -> Int {
        if let existing = binaries.firstIndex(where: { $0.flags == flags && $0.content == content }) { return existing }
        binaries.append(InnerBinary(flags: flags, content: content))
        releasedBinaries.insert(binaries.count - 1)
        return binaries.count - 1
    }

    /// The pool references of these entries and of their history items, at any depth.
    static func binaryRefs(_ entries: some Sequence<Entry>) -> Set<Int> {
        var refs = Set<Int>()
        forEachItem(entries) { refs.formUnion($0.binaries.map(\.ref)) }
        return refs
    }

    /// Marks the pool binaries these references name as released by an edit: the next save drops each one that nothing
    /// refers to then (`compactPool`). Nothing moves in memory. A binary unreferenced when the file was read is never
    /// released, so it stays (KDBX-NOTES G6); a deleted attachment does not stay in the file.
    mutating func release(_ refs: Set<Int>) {
        releasedBinaries.formUnion(refs.filter { binaries.indices.contains($0) })
    }

    /// `uuids` without repeats, each at its first place. A malformed file can hold one UUID twice (two icons, two
    /// objects of a tree); a second `DeletedObject` row for it would log the same deletion again (#196).
    static func firstOccurrences(_ uuids: some Sequence<UUID>) -> [UUID] {
        var seen = Set<UUID>()
        return uuids.filter { seen.insert($0).inserted }
    }

    // MARK: Walks

    /// Calls `body` on these entries and on every history item below them, a history item's own history included
    /// (the reader keeps that level), without recursion.
    static func forEachItem(_ entries: some Sequence<Entry>, _ body: (Entry) -> Void) {
        var pending = Array(entries)
        while let item = pending.popLast() {
            body(item)
            pending += item.history
        }
    }

    /// Calls `body` on every group of the tree, without recursion.
    static func forEachGroup(_ root: Group, _ body: (Group) -> Void) {
        var pending = [root]
        while let group = pending.popLast() {
            body(group)
            pending += group.groups
        }
    }
}
