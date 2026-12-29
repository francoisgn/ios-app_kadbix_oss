// SPDX-License-Identifier: MPL-2.0
import Foundation

// Edits of the model (LOT-014, docs/lots/LOT-014-model-edits.md): entries and groups by UUID, the history of an entry,
// moves, the recycle bin. Sources: the XSD annotations of `DeletedObjects`, `Times/LocationChanged`,
// `PreviousParentGroup`, `Meta/RecycleBinUUID`, `Meta/HistoryMax*` (https://keepass.info/help/download/KDBX_XML.xsd)
// and the KeePass entry help on history (https://keepass.info/help/v2/entry.html#hst). Gaps: KDBX-NOTES G21-G24.
// Every edit is all-or-nothing: it checks first, or works on a copy, and throws with the database unchanged.

/// Why an edit was refused; the database is unchanged.
public enum DatabaseEditError: Error, Equatable, Sendable {
    /// No group with this UUID in the tree.
    case unknownGroup(UUID)
    /// No entry with this UUID in the tree (history items do not count).
    case unknownEntry(UUID)
    /// A group or an entry of the tree already has this UUID.
    case uuidInUse(UUID)
    /// The zero UUID names no object (the XSD gives it a meaning only for `RecycleBinUUID`).
    case zeroUUID
    /// The root group cannot be moved or deleted.
    case rootGroup
    /// The recycle bin group itself cannot be deleted; empty it instead.
    case recycleBin
    /// A group cannot move into itself or into one of its descendants.
    case intoOwnSubtree(UUID)
    /// The group cannot take an object that is moved there, for this reason (a missing one is `unknownGroup`).
    case destination(UUID, DestinationProblem)
    /// Only an object inside the recycle bin can be restored.
    case notInRecycleBin(UUID)
    /// No history item at this index.
    case historyIndex(Int)
}

/// What a delete did.
public enum DeletionOutcome: Equatable, Sendable {
    /// Moved into the recycle bin: it can be restored.
    case recycled
    /// Removed for good and logged in `DeletedObjects`.
    case deleted
}

extension Database {
    // MARK: Lookup

    /// The group with this UUID, if it is in the tree.
    public func group(_ uuid: UUID) -> Group? {
        TreeIndex(root).groupPath(uuid).map { group(at: $0) }
    }

    /// The entry with this UUID, if it is in the tree (not a history item).
    public func entry(_ uuid: UUID) -> Entry? {
        TreeIndex(root).entryLocation(uuid).map { group(at: $0.group).entries[$0.index] }
    }

    /// The UUID of the group that holds this entry.
    public func parent(ofEntry uuid: UUID) -> UUID? {
        TreeIndex(root).entryLocation(uuid).map { group(at: $0.group).uuid }
    }

    /// The UUID of the group that holds this group; nil for the root.
    public func parent(ofGroup uuid: UUID) -> UUID? {
        guard let path = TreeIndex(root).groupPath(uuid), !path.isEmpty else { return nil }
        return group(at: path.dropLast()).uuid
    }

    // MARK: Add and update

    /// Adds `entry` at the end of the group `parent`; unset times become `now`.
    public mutating func add(_ entry: Entry, to parent: UUID, now: KDBXTimestamp) throws(DatabaseEditError) {
        let index = TreeIndex(root)
        try index.checkNew(entry.uuid)
        let path = try index.path(ofGroup: parent)
        var entry = entry
        entry.times = Self.filled(entry.times, now: now)
        Self.modify(&root, path: path[...]) { $0.entries.append(entry) }
    }

    /// Adds `group`, with what it holds, at the end of the group `parent`; unset times become `now`.
    public mutating func add(_ group: Group, to parent: UUID, now: KDBXTimestamp) throws(DatabaseEditError) {
        let index = TreeIndex(root)
        let inner = TreeIndex(group)
        if let duplicate = inner.duplicate { throw .uuidInUse(duplicate) }
        for uuid in inner.uuids {
            try index.checkNew(uuid)
        }
        let path = try index.path(ofGroup: parent)
        var group = group
        group.times = Self.filled(group.times, now: now)
        Self.modify(&root, path: path[...]) { $0.groups.append(group) }
    }

    /// Replaces the entry with `entry`'s UUID (KeePass entry help, History): the stored state, without its own history,
    /// is appended to the history; the new state keeps the stored UUID, history and creation time; last modification
    /// becomes `now`; then the vault's history limits apply. Where the entry is stays the tree's (`PreviousParentGroup`,
    /// `LocationChanged`), so a copy read before a move does not undo it. Call it only when something changed.
    public mutating func update(_ entry: Entry, now: KDBXTimestamp) throws(DatabaseEditError) {
        guard let location = TreeIndex(root).entryLocation(entry.uuid) else { throw .unknownEntry(entry.uuid) }
        let maxItems = meta.historyMaxItems
        let maxSize = meta.historyMaxSize
        let pool = binaries
        let released = Self.modify(&root, path: location.group[...]) { group in
            let stored = group.entries[location.index]
            var snapshot = stored
            snapshot.history = []
            var updated = entry
            updated.history = stored.history + [snapshot]
            updated.previousParentGroup = stored.previousParentGroup
            var times = updated.times ?? Times()
            times.creation = stored.times?.creation ?? times.creation
            times.locationChanged = stored.times?.locationChanged ?? times.locationChanged
            times.lastModification = now
            updated.times = times
            updated.history = Self.limited(updated.history, maxItems: maxItems, maxSize: maxSize, pool: pool)
            group.entries[location.index] = updated
            return Self.binaryRefs([stored])
        }
        release(released)
    }

    /// Replaces the fields of the group with `group`'s UUID; its entries and subgroups, its creation time and where it
    /// is (`PreviousParentGroup`, `LocationChanged`) stay. Last modification becomes `now`.
    public mutating func update(_ group: Group, now: KDBXTimestamp) throws(DatabaseEditError) {
        let path = try TreeIndex(root).path(ofGroup: group.uuid)
        Self.modify(&root, path: path[...]) { stored in
            var updated = group
            updated.entries = stored.entries
            updated.groups = stored.groups
            updated.previousParentGroup = stored.previousParentGroup
            var times = updated.times ?? Times()
            times.creation = stored.times?.creation ?? times.creation
            times.locationChanged = stored.times?.locationChanged ?? times.locationChanged
            times.lastModification = now
            updated.times = times
            stored = updated
        }
    }

    /// Removes the history items at `offsets` of an entry (KeePass entry help, History). Nothing is logged in
    /// `DeletedObjects`: a history item has its entry's UUID (XSD comment on `KUuid`).
    public mutating func removeHistory(of uuid: UUID, at offsets: IndexSet) throws(DatabaseEditError) {
        guard let location = TreeIndex(root).entryLocation(uuid) else { throw .unknownEntry(uuid) }
        let count = group(at: location.group).entries[location.index].history.count
        if let bad = offsets.first(where: { $0 < 0 || $0 >= count }) { throw .historyIndex(bad) }
        let released = Self.modify(&root, path: location.group[...]) { group in
            let history = group.entries[location.index].history
            group.entries[location.index].history = history.enumerated().filter { !offsets.contains($0.offset) }.map(\.element)
            return Self.binaryRefs(offsets.map { history[$0] })
        }
        release(released)
    }

    // MARK: Move

    /// Moves an entry to the end of the group `parent`: `PreviousParentGroup` becomes the old parent and
    /// `LocationChanged` becomes `now` (XSD). Moving to the current parent does nothing.
    public mutating func moveEntry(_ uuid: UUID, to parent: UUID, now: KDBXTimestamp) throws(DatabaseEditError) {
        let index = TreeIndex(root)
        guard let location = index.entryLocation(uuid) else { throw .unknownEntry(uuid) }
        let target = try index.path(ofGroup: parent)
        guard target != location.group else { return }
        let oldParent = group(at: location.group).uuid
        var entry = group(at: location.group).entries[location.index]
        entry.previousParentGroup = oldParent
        entry.times = Self.moved(entry.times, now: now)
        Self.modify(&root, path: location.group[...]) { $0.entries.remove(at: location.index) }
        // Removing an entry changes no group path.
        Self.modify(&root, path: target[...]) { $0.entries.append(entry) }
    }

    /// Moves a group, with what it holds, to the end of the group `parent`; same rules as `moveEntry`. Refused for the
    /// root and into the group itself or one of its descendants.
    public mutating func moveGroup(_ uuid: UUID, to parent: UUID, now: KDBXTimestamp) throws(DatabaseEditError) {
        let index = TreeIndex(root)
        let path = try index.path(ofGroup: uuid)
        guard !path.isEmpty else { throw .rootGroup }
        let target = try index.path(ofGroup: parent)
        if target.starts(with: path) { throw .intoOwnSubtree(uuid) }
        guard Array(path.dropLast()) != target else { return }
        var moving = group(at: path)
        moving.previousParentGroup = group(at: path.dropLast()).uuid
        moving.times = Self.moved(moving.times, now: now)
        Self.modify(&root, path: path.dropLast()) { $0.groups.remove(at: path[path.count - 1]) }
        // The target path is still valid unless it went through a later sibling of the removed group.
        let adjusted = Self.adjusted(target, afterRemoving: path)
        Self.modify(&root, path: adjusted[...]) { $0.groups.append(moving) }
    }

    // MARK: Paths

    func group(at path: some Collection<Int>) -> Group {
        var group = root
        for index in path { group = group.groups[index] }
        return group
    }

    /// Runs `body` on the group at `path` below `group`, in place, without recursion: a tree can be as deep as the
    /// read-back limit allows (4 096 levels), deeper than a 512 KiB thread stack takes one frame per level. Each group
    /// on the way is swapped out of its parent (so it is uniquely held and edited without a copy), then put back.
    static func modify<R>(_ group: inout Group, path: ArraySlice<Int>, _ body: (inout Group) throws -> R) rethrows -> R {
        var ancestors: [Group] = []
        ancestors.reserveCapacity(path.count)
        var current = Group(uuid: zeroUUID)
        swap(&current, &group)
        for index in path {
            var child = Group(uuid: zeroUUID)
            swap(&child, &current.groups[index])
            ancestors.append(current)
            current = child
        }
        defer {
            for index in path.reversed() {
                var parent = ancestors.removeLast()
                swap(&parent.groups[index], &current)
                current = parent
            }
            swap(&group, &current)
        }
        return try body(&current)
    }

    /// `path` after the group at `removed` left its parent: a later sibling on the way moves up by one.
    static func adjusted(_ path: [Int], afterRemoving removed: [Int]) -> [Int] {
        let depth = removed.count - 1
        guard path.count > depth, Array(path.prefix(depth)) == Array(removed.prefix(depth)),
              path[depth] > removed[depth] else { return path }
        var adjusted = path
        adjusted[depth] -= 1
        return adjusted
    }

    static func filled(_ times: Times?, now: KDBXTimestamp) -> Times {
        var times = times ?? Times()
        times.creation = times.creation ?? now
        times.lastModification = times.lastModification ?? now
        times.lastAccess = times.lastAccess ?? now
        times.locationChanged = times.locationChanged ?? now
        return times
    }

    static func moved(_ times: Times?, now: KDBXTimestamp) -> Times {
        var times = times ?? Times()
        times.locationChanged = now
        return times
    }
}

/// Where each group and entry of a tree is: each group by its parent and its index there, each entry by its group and
/// its index. Built without recursion, linear in the size of the tree; a path is walked up on demand, linear in the
/// depth (the tree is as deep as the file allows, up to the read-back depth limit).
struct TreeIndex {
    private var groupSlots: [UUID: (parent: UUID?, index: Int)] = [:]
    private var entrySlots: [UUID: (group: UUID, index: Int)] = [:]
    /// A UUID found more than once in the tree (a group's, an entry's, or both), if any. Two groups or two entries
    /// with one UUID: the first one found is the one indexed. A group and an entry with one UUID: both are indexed,
    /// each in its own table, so a file the reader accepts stays editable everywhere.
    private(set) var duplicate: UUID?

    init(_ root: Group) {
        groupSlots[root.uuid] = (nil, 0)
        var pending = [root]
        while let group = pending.popLast() {
            for (index, entry) in group.entries.enumerated() {
                if groupSlots[entry.uuid] != nil { duplicate = duplicate ?? entry.uuid }
                if entrySlots[entry.uuid] != nil {
                    duplicate = duplicate ?? entry.uuid
                } else {
                    entrySlots[entry.uuid] = (group.uuid, index)
                }
            }
            for (index, child) in group.groups.enumerated().reversed() {
                if entrySlots[child.uuid] != nil { duplicate = duplicate ?? child.uuid }
                if groupSlots[child.uuid] != nil {
                    duplicate = duplicate ?? child.uuid
                } else {
                    groupSlots[child.uuid] = (group.uuid, index)
                    pending.append(child)
                }
            }
        }
    }

    /// Every group and entry UUID of the tree.
    var uuids: [UUID] { Array(groupSlots.keys) + Array(entrySlots.keys) }

    /// The child indexes from the root down to the group; empty for the root, nil when absent.
    func groupPath(_ uuid: UUID) -> [Int]? {
        guard var slot = groupSlots[uuid] else { return nil }
        var reversed: [Int] = []
        while let parent = slot.parent {
            reversed.append(slot.index)
            guard let next = groupSlots[parent] else { return nil }
            slot = next
        }
        return reversed.reversed()
    }

    /// The path of the entry's group and the entry's index in it.
    func entryLocation(_ uuid: UUID) -> (group: [Int], index: Int)? {
        guard let slot = entrySlots[uuid], let path = groupPath(slot.group) else { return nil }
        return (path, slot.index)
    }

    func path(ofGroup uuid: UUID) throws(DatabaseEditError) -> [Int] {
        guard let path = groupPath(uuid) else { throw .unknownGroup(uuid) }
        return path
    }

    func checkNew(_ uuid: UUID) throws(DatabaseEditError) {
        if uuid == zeroUUID { throw .zeroUUID }
        if groupSlots[uuid] != nil || entrySlots[uuid] != nil { throw .uuidInUse(uuid) }
    }
}

// Public constructors for the objects an app creates and then adds (`add(_:to:now:)`); in extensions, so the
// memberwise initialisers the reader uses stay.
extension Group {
    /// An empty group with a fresh UUID; its times are filled when it is added.
    public init(name: String) {
        self.init(uuid: UUID(), name: name)
    }
}

extension Entry {
    /// An entry with a fresh UUID and these fields; its times are filled when it is added.
    public init(fields: [EntryField]) {
        self.init(uuid: UUID(), fields: fields)
    }
}

extension EntryField {
    /// A field with this key and value.
    public init(key: String, value: EntryValue) {
        self.init(key: key, value: value, unknown: UnknownXML())
    }
}

extension EntryValue {
    /// A protected value (written with `Protected="True"`) holding the UTF-8 bytes of `text` in wipeable storage.
    public static func secret(_ text: String) -> EntryValue {
        .protected(SecretBytes(Array(text.utf8)))
    }
}
