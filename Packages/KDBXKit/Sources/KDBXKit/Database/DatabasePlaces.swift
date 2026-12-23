// SPDX-License-Identifier: MPL-2.0
import Foundation

// Where the objects of a tree are and where they can go, for the screens that move and restore (#213). The edits
// themselves are LOT-014's (`moveEntry`, `moveGroup`, `restoreEntry`, `restoreGroup`): this file only names an object of
// either kind for them, and says beforehand what they would refuse. Walks are without recursion, as in `TreeIndex`.

/// An entry or a group, by its UUID. The kind is part of the name: a file may give one UUID to a group and an entry (#195).
public enum DatabaseObject: Hashable, Sendable {
    case entry(UUID)
    case group(UUID)

    /// The object's UUID.
    public var uuid: UUID {
        switch self {
        case .entry(let uuid), .group(let uuid): uuid
        }
    }
}

/// A group of the tree as a place to move to.
public struct MoveDestination: Identifiable, Equatable, Sendable {
    /// Why the object cannot go to this group.
    public enum Refusal: Equatable, Sendable {
        /// It is there already.
        case current
        /// It is the group being moved.
        case itself
        /// It is inside the group being moved.
        case insideItself
        /// More than one group has its UUID, or a group above it does: the object could land in another one.
        case repeatedUUID
    }

    /// Its position in the list: a file may repeat a UUID.
    public let id: Int
    public let group: UUID
    public let name: String
    /// How many groups are above it; 0 for the top group.
    public let depth: Int
    /// The name of the group that holds it; nil for the top group.
    public let parentName: String?
    /// Nil: the object can go there.
    public let refusal: Refusal?
}

extension Database {
    /// The UUID of the group that is the recycle bin (`Meta/RecycleBinUUID`), whether the bin is on or off; nil when there
    /// is none, and for a root named as the bin.
    public var recycleBinGroup: UUID? { binUUID(TreeIndex(root)) }

    /// The UUID of the group that holds the object; nil for the root and for an object that is not in the tree.
    public func parent(of object: DatabaseObject) -> UUID? {
        switch object {
        case .entry(let uuid): parent(ofEntry: uuid)
        case .group(let uuid): parent(ofGroup: uuid)
        }
    }

    /// Whether the group is the recycle bin or inside it (LOT-014, KDBX-NOTES G23 and G24).
    public func isInRecycleBin(group uuid: UUID) -> Bool {
        let index = TreeIndex(root)
        guard let bin = binUUID(index), let binPath = index.groupPath(bin), let path = index.groupPath(uuid) else { return false }
        return path.starts(with: binPath)
    }

    /// Whether the object is inside the recycle bin, so that it can be restored. The bin itself is not.
    public func canRestore(_ object: DatabaseObject) -> Bool {
        parent(of: object).map { isInRecycleBin(group: $0) } ?? false
    }

    /// Throws what keeps the object where it is, whatever the destination: it is not in the tree, it is the root, or it is
    /// the recycle bin (`deleteGroup` refuses the bin too: it stays where every client finds it).
    public func checkMovable(_ object: DatabaseObject) throws(DatabaseEditError) {
        switch object {
        case .entry(let uuid):
            if entry(uuid) == nil { throw .unknownEntry(uuid) }
        case .group(let uuid):
            if group(uuid) == nil { throw .unknownGroup(uuid) }
            if uuid == root.uuid { throw .rootGroup }
            if uuid == recycleBinGroup { throw .recycleBin }
        }
    }

    /// Every group as a place for `object` (nil: a new entry), in document order, the root first; the recycle bin and what
    /// it holds are left out, since moving there is deleting.
    public func moveDestinations(for object: DatabaseObject?) -> [MoveDestination] {
        let bin = recycleBinGroup
        let current = object.flatMap { parent(of: $0) }
        let uneditable = uneditableUUIDs
        let moved: UUID? = if case .group(let uuid) = object { uuid } else { nil }
        var list: [MoveDestination] = []
        var pending = [PendingDestination(group: root, depth: 0, parentName: nil, isInside: false)]
        while let next = pending.popLast() {
            let group = next.group
            let isMoved = group.uuid == moved
            let refusal: MoveDestination.Refusal? = if isMoved {
                .itself
            } else if next.isInside {
                .insideItself
            } else if group.uuid == current {
                .current
            } else if uneditable.contains(group.uuid) {
                .repeatedUUID
            } else {
                nil
            }
            list.append(MoveDestination(
                id: list.count, group: group.uuid, name: group.name, depth: next.depth, parentName: next.parentName, refusal: refusal))
            for child in group.groups.reversed() where child.uuid != bin {
                pending.append(PendingDestination(
                    group: child, depth: next.depth + 1, parentName: group.name, isInside: next.isInside || isMoved))
            }
        }
        return list
    }

    /// Moves the object to the end of the group `parent`. Returns whether it moved: not when it was there already.
    @discardableResult
    public mutating func move(_ object: DatabaseObject, to parent: UUID, now: KDBXTimestamp) throws(DatabaseEditError) -> Bool {
        try checkMovable(object)
        guard self.parent(of: object) != parent else { return false }
        switch object {
        case .entry(let uuid): try moveEntry(uuid, to: parent, now: now)
        case .group(let uuid): try moveGroup(uuid, to: parent, now: now)
        }
        return true
    }

    /// Restores the object from the recycle bin (`restoreEntry`, `restoreGroup`). Returns where it went.
    @discardableResult
    public mutating func restore(_ object: DatabaseObject, now: KDBXTimestamp) throws(DatabaseEditError) -> RestoredPlace {
        let previous: UUID?
        switch object {
        case .entry(let uuid):
            previous = entry(uuid)?.previousParentGroup
            try restoreEntry(uuid, now: now)
        case .group(let uuid):
            previous = group(uuid)?.previousParentGroup
            try restoreGroup(uuid, now: now)
        }
        let place = parent(of: object) ?? root.uuid
        return RestoredPlace(group: place, isPrevious: place == previous)
    }
}

/// A group that `moveDestinations` has still to list.
private struct PendingDestination {
    let group: Group
    let depth: Int
    let parentName: String?
    /// Below the group being moved.
    let isInside: Bool
}

/// Where a restored object went.
public struct RestoredPlace: Equatable, Sendable {
    public let group: UUID
    /// The group it was deleted from (`PreviousParentGroup`); false: that one is not known, gone or in the bin, and the
    /// object is in the root (`Database.restoreEntry`).
    public let isPrevious: Bool
}
