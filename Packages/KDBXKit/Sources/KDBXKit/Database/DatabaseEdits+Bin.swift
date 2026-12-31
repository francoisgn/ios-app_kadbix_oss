// SPDX-License-Identifier: MPL-2.0
import Foundation

// History limits, deletes, the recycle bin and restoring from it (LOT-014). Sources: XSD `Meta/HistoryMaxItems`,
// `Meta/HistoryMaxSize`, `Meta/RecycleBinUUID` ("Zero UUID = create new group when necessary"), `TDeletedObjects`
// ("When the user deletes an object (group, entry, ...), an item is created in this list"),
// `PreviousParentGroup` ("can for instance be used by a recycle bin restoration command"). Gaps: KDBX-NOTES G21-G24.
extension Database {
    // MARK: History limits

    /// `history` within `HistoryMaxItems` and `HistoryMaxSize`, the oldest items removed first; −1 and absent mean
    /// no limit (XSD; KDBX-NOTES G21).
    static func limited(_ history: [Entry], maxItems: Int32?, maxSize: Int64?, pool: [InnerBinary]) -> [Entry] {
        withinLimits(history, maxItems: maxItems, maxSize: maxSize, pool: pool, keeping: nil).map { history[$0] }
    }

    /// The indexes of the items those limits leave. The item at `kept` stays, and is over the limits unless
    /// `isCounted` (a merge, G37).
    static func withinLimits(
        _ history: [Entry], maxItems: Int32?, maxSize: Int64?, pool: [InnerBinary], keeping kept: Int?, isCounted: Bool = false
    ) -> [Int] {
        let removable = history.indices.filter { $0 != kept }
        var removed = 0
        if let maxItems, maxItems >= 0 {
            removed = min(max((isCounted ? history.count : removable.count) - Int(maxItems), 0), removable.count)
        }
        if let maxSize, maxSize >= 0 {
            var size = historySize(removable.dropFirst(removed).map { history[$0] }, pool: pool)
            if isCounted, let kept { size += historySize([history[kept]], pool: pool) }
            while size > maxSize, removed < removable.count {
                size -= historySize([history[removable[removed]]], pool: pool)
                removed += 1
            }
        }
        let gone = Set(removable.prefix(removed))
        return history.indices.filter { !gone.contains($0) }
    }

    /// The estimated size of history items in bytes (KDBX-NOTES G22): UTF-8 bytes of field keys and values, of custom
    /// data keys and values and of tags, plus the content size of each pool binary referred to (dangling: 0).
    static func historySize(_ items: [Entry], pool: [InnerBinary]) -> Int64 {
        var total = 0
        for item in items {
            for field in item.fields {
                total += field.key.utf8.count
                switch field.value {
                case .plain(let text): total += text.utf8.count
                case .protected(let secret): total += secret.bytes.count
                }
            }
            for data in item.customData { total += data.key.utf8.count + data.value.utf8.count }
            total += item.tags.utf8.count
            for binary in item.binaries where pool.indices.contains(binary.ref) {
                total += pool[binary.ref].content.count
            }
        }
        return Int64(total)
    }

    // MARK: Delete

    /// Deletes an entry: into the recycle bin when it is on (`RecycleBinEnabled` not "False", KDBX-NOTES G23) and the
    /// entry is not already in it, creating the bin under the root with `recycleBinName` when `RecycleBinUUID` is absent,
    /// zero or names no group; otherwise for good, logged in `DeletedObjects`.
    @discardableResult
    public mutating func deleteEntry(
        _ uuid: UUID, recycleBinName: String, now: KDBXTimestamp
    ) throws(DatabaseEditError) -> DeletionOutcome {
        let index = TreeIndex(root)
        guard let location = index.entryLocation(uuid) else { throw .unknownEntry(uuid) }
        if recycles(index: index, parentPath: location.group) {
            // Checked above: the entry exists and the bin is a group, so the move cannot fail.
            try moveEntry(uuid, to: recycleBin(name: recycleBinName, now: now), now: now)
            return .recycled
        }
        let removed = Self.modify(&root, path: location.group[...]) { $0.entries.remove(at: location.index) }
        logDeleted([], entries: [consume removed], now: now)
        return .deleted
    }

    /// Deletes a group with everything below it, by the rules of `deleteEntry`; for good, every group and entry of the
    /// subtree is logged in `DeletedObjects`. Refused for the root, for the recycle bin and for a group that holds it.
    @discardableResult
    public mutating func deleteGroup(
        _ uuid: UUID, recycleBinName: String, now: KDBXTimestamp
    ) throws(DatabaseEditError) -> DeletionOutcome {
        let index = TreeIndex(root)
        let path = try index.path(ofGroup: uuid)
        switch deletionRefusal(ofGroupAt: path, index: index) {
        case nil: break
        case .topGroup?: throw .rootGroup
        default: throw .recycleBin
        }
        if recycles(index: index, parentPath: Array(path.dropLast())) {
            // Checked above: not the root, and the bin is not inside the group, so the move cannot fail.
            try moveGroup(uuid, to: recycleBin(name: recycleBinName, now: now), now: now)
            return .recycled
        }
        let removed = Self.modify(&root, path: path.dropLast()) { $0.groups.remove(at: path[path.count - 1]) }
        logDeleted([consume removed], entries: [], now: now)
        return .deleted
    }

    /// Deletes for good everything in the recycle bin; the bin group stays. Nothing happens without a bin.
    public mutating func emptyRecycleBin(now: KDBXTimestamp) {
        let index = TreeIndex(root)
        guard let bin = binUUID(index), let path = index.groupPath(bin) else { return }
        let (groups, entries) = Self.modify(&root, path: path[...]) { bin in
            defer { bin.groups = []; bin.entries = [] }
            return (bin.groups, bin.entries)
        }
        logDeleted(consume groups, entries: entries, now: now)
    }

    /// Moves an entry out of the recycle bin, to its `PreviousParentGroup` when that group exists outside the bin,
    /// otherwise to the root. Refused for an entry not in the bin. The kind is named, as for delete: a tree read from a
    /// file may hold a group and an entry with one UUID, and each stays restorable (#195).
    public mutating func restoreEntry(_ uuid: UUID, now: KDBXTimestamp) throws(DatabaseEditError) {
        let index = TreeIndex(root)
        guard let location = index.entryLocation(uuid) else { throw .unknownEntry(uuid) }
        let previous = group(at: location.group).entries[location.index].previousParentGroup
        let target = try restoreTarget(uuid, parentPath: location.group, previous: previous, index: index)
        try moveEntry(uuid, to: target, now: now)
    }

    /// Moves a group, with what it holds, out of the recycle bin, by the rules of `restoreEntry`.
    public mutating func restoreGroup(_ uuid: UUID, now: KDBXTimestamp) throws(DatabaseEditError) {
        let index = TreeIndex(root)
        let path = try index.path(ofGroup: uuid)
        guard !path.isEmpty else { throw .notInRecycleBin(uuid) }
        let target = try restoreTarget(uuid, parentPath: Array(path.dropLast()), previous: group(at: path).previousParentGroup,
                                       index: index)
        try moveGroup(uuid, to: target, now: now)
    }

    /// Where an object whose parent is at `parentPath` is restored: `previous` when that group exists outside the bin,
    /// otherwise the root. Throws when the parent is not the bin or inside it.
    private func restoreTarget(
        _ uuid: UUID, parentPath: [Int], previous: UUID?, index: TreeIndex
    ) throws(DatabaseEditError) -> UUID {
        guard let bin = binUUID(index), let binPath = index.groupPath(bin), parentPath.starts(with: binPath) else {
            throw .notInRecycleBin(uuid)
        }
        if let previous, let previousPath = index.groupPath(previous), !previousPath.starts(with: binPath) {
            return previous
        }
        return root.uuid
    }

    // MARK: Bin helpers

    /// Why the group at `path` is never deleted: it is the root, the recycle bin, or a group that holds the bin, which cannot go
    /// into itself. Nil: it can be.
    func deletionRefusal(ofGroupAt path: [Int], index: TreeIndex) -> DeletionRefusal? {
        if path.isEmpty { return .topGroup }
        guard let bin = binUUID(index), let binPath = index.groupPath(bin), binPath.starts(with: path) else { return nil }
        return binPath == path ? .recycleBin : .holdsRecycleBin
    }

    /// The recycle bin's UUID when `RecycleBinUUID` names a group of the tree other than the root: a root bin (corrupt
    /// or crafted file) would make every delete final and emptying the bin wipe the vault, so it names no bin.
    func binUUID(_ index: TreeIndex) -> UUID? {
        guard let bin = meta.recycleBinUUID, bin != zeroUUID, bin != root.uuid, index.groupPath(bin) != nil else {
            return nil
        }
        return bin
    }

    /// Whether a delete under the group at `parentPath` goes to the bin: the bin is on and that group is not the bin
    /// or inside it.
    func recycles(index: TreeIndex, parentPath: [Int]) -> Bool {
        guard meta.recycleBinEnabled != false else { return false }
        guard let bin = binUUID(index), let binPath = index.groupPath(bin) else { return true }
        return !parentPath.starts(with: binPath)
    }

    /// The recycle bin's UUID, after creating the bin under the root with `name` when `RecycleBinUUID` is absent, zero
    /// or names no group (XSD: "Zero UUID = create new group when necessary"). Edits in place: a copy of a deep tree
    /// would later be freed one level per stack frame.
    private mutating func recycleBin(name: String, now: KDBXTimestamp) -> UUID {
        if let existing = binUUID(TreeIndex(root)) { return existing }
        var created = Group(uuid: UUID(), name: name)
        created.times = Self.filled(nil, now: now)
        root.groups.append(created)
        meta.recycleBinUUID = created.uuid
        meta.recycleBinChanged = now
        return created.uuid
    }

    /// Appends a `DeletedObject` for each group and entry of these subtrees, already out of the tree, in document order, once per
    /// UUID (a malformed file can repeat one, #196), and not for a UUID that an object of the tree still has: a merge could
    /// delete that one (KDBX-NOTES G27). Frees them one group at a time: without recursion, both for the walk
    /// and for the release (a subtree can be 4 096 levels deep): each popped group dies at the end of its turn while
    /// `pending` still holds its children.
    /// Their pool references are released: a save drops those nothing else uses (G6).
    mutating func logDeleted(_ groups: consuming [Group], entries: [Entry], now: KDBXTimestamp) {
        var log = entries.map(\.uuid)
        var released = Self.binaryRefs(entries)
        var pending = Array(groups.reversed())
        groups = []
        while let group = pending.popLast() {
            log.append(group.uuid)
            log += group.entries.map(\.uuid)
            released.formUnion(Self.binaryRefs(group.entries))
            pending += group.groups.reversed()
        }
        let live = liveUUIDs
        deletedObjects += Self.firstOccurrences(log).filter { !live.contains($0) }.map { DeletedObject(uuid: $0, deletionTime: now) }
        release(released)
    }

}
