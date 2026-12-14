// SPDX-License-Identifier: MPL-2.0
import Foundation

// Custom icons and attachments (LOT-014 part 2, docs/lots/LOT-014-model-edits.md). Sources: XSD `Meta/CustomIcons`
// (`TCustomIcon`: UUID, Data, 4.1 Name and LastModificationTime), `CustomIconUUID`, `Binary` references into the pool
// (kdbx.html "Inner header", field 3); docs/specs/README.md §3: deleted icons are logged in DeletedObjects (4.1).
// Pool rules: KDBX-NOTES G6. Walks are iterative: a tree can be 4 096 levels deep (see `Database.modify`).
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

    /// Removes the custom icons no group, entry or history item uses, logs each in `DeletedObjects`, and returns their
    /// UUIDs in `Meta/CustomIcons` order.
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
        deletedObjects += unused.map { DeletedObject(uuid: $0, deletionTime: now) }
        return unused
    }

    // MARK: Attachments

    /// The pool index of a binary with this content and protection flag: an existing identical one (KDBX-NOTES G6) or
    /// a new one appended. An entry refers to it with `EntryBinary(key:ref:)`, then `update` saves the entry.
    public mutating func attachmentReference(_ content: [UInt8], protectInMemory: Bool) -> Int {
        let flags: UInt8 = protectInMemory ? InnerBinary.protectFlag : 0
        if let existing = binaries.firstIndex(where: { $0.flags == flags && $0.content == content }) { return existing }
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

    /// Drops the pool binaries among `candidates` (references an edit just released) that nothing in the tree uses any
    /// more, and renumbers every reference. A binary already unreferenced when the file was read is not a candidate,
    /// so it stays (KDBX-NOTES G6); a deleted attachment does not stay in the file.
    mutating func dropUnreferencedBinaries(among candidates: Set<Int>) {
        let oldCount = binaries.count
        var dropped = candidates.filter { binaries.indices.contains($0) }
        guard !dropped.isEmpty else { return }
        Self.forEachGroup(root) { group in dropped.subtract(Self.binaryRefs(group.entries)) }
        guard !dropped.isEmpty else { return }
        var mapping = [Int](repeating: -1, count: oldCount)
        var kept: [InnerBinary] = []
        for (index, binary) in binaries.enumerated() where !dropped.contains(index) {
            mapping[index] = kept.count
            kept.append(binary)
        }
        let newCount = kept.count
        binaries = kept
        // A dangling reference stays dangling, past the new end (as in `deduplicatePool`).
        Self.forEachEntry(&root) { entry in
            func renumber(_ item: inout Entry) {
                for index in item.binaries.indices {
                    let ref = item.binaries[index].ref
                    if ref >= oldCount {
                        item.binaries[index].ref = newCount + (ref - oldCount)
                    } else if ref >= 0 {
                        item.binaries[index].ref = mapping[ref]
                    }
                }
            }
            renumber(&entry)
            for index in entry.history.indices { renumber(&entry.history[index]) }
        }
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

    /// Runs `body` on every entry of the tree, in place and without recursion: each group on the way is swapped out of
    /// its parent and put back, as in `modify`.
    static func forEachEntry(_ root: inout Group, _ body: (inout Entry) -> Void) {
        var frames: [(group: Group, index: Int)] = []
        var current = Group(uuid: UUID.zero)
        swap(&current, &root)
        for index in current.entries.indices { body(&current.entries[index]) }
        var next = 0
        while true {
            if next < current.groups.count {
                var child = Group(uuid: UUID.zero)
                swap(&child, &current.groups[next])
                frames.append((current, next))
                current = child
                for index in current.entries.indices { body(&current.entries[index]) }
                next = 0
            } else if var frame = frames.popLast() {
                swap(&frame.group.groups[frame.index], &current)
                current = frame.group
                next = frame.index + 1
            } else {
                break
            }
        }
        swap(&root, &current)
    }
}
