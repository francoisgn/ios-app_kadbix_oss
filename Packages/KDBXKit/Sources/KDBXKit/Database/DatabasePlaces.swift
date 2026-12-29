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
    /// The group's UUID.
    public let group: UUID
    /// The group's name, as stored; it can be empty.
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
        let index = TreeIndex(root)
        let parent: [Int]? = switch object {
        case .entry(let uuid): index.entryLocation(uuid)?.group
        case .group(let uuid): index.groupPath(uuid).flatMap { $0.isEmpty ? nil : $0.dropLast() }
        }
        guard let parent, let bin = binUUID(index), let binPath = index.groupPath(bin) else { return false }
        return parent.starts(with: binPath)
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

    /// What keeps the group from taking an object, moved or restored; nil: nothing. The one rule for both.
    public func destinationProblem(_ uuid: UUID?) -> DestinationProblem? {
        // Over the whole tree: the index skips what is below the second group with one UUID, and would call it missing. A
        // group, since an entry's UUID may repeat too and names no place (#300).
        var isGroup = false
        Self.forEachGroup(root) { if $0.uuid == uuid { isGroup = true } }
        guard let uuid, isGroup else { return .missing }
        if uneditableUUIDs.contains(uuid) { return .repeatedUUID }
        return isInRecycleBin(group: uuid) ? .inRecycleBin : nil
    }

    /// Every group as a place for `object` (nil: a new entry), in document order, the root first; the recycle bin and what
    /// it holds are left out: moving there is deleting (`delete`).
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

    /// Moves the object to the end of the group `parent`. Returns whether it moved: not when it was there already. A group that
    /// cannot take it (`destinationProblem`) is refused: into the bin, an object goes by `delete`.
    @discardableResult
    public mutating func move(_ object: DatabaseObject, to parent: UUID, now: KDBXTimestamp) throws(DatabaseEditError) -> Bool {
        try checkMovable(object)
        guard self.parent(of: object) != parent else { return false }
        switch destinationProblem(parent) {
        case nil: break
        case .missing?: throw .unknownGroup(parent)
        case let problem?: throw .destination(parent, problem)
        }
        switch object {
        case .entry(let uuid): try moveEntry(uuid, to: parent, now: now)
        case .group(let uuid): try moveGroup(uuid, to: parent, now: now)
        }
        return true
    }

    /// Restores the object from the recycle bin (`restoreEntry`, `restoreGroup`). Returns where it went. A previous parent whose
    /// UUID repeats is no place to restore to, as it is none to move to: the root then, by a move. Refused (`uuidInUse`) when
    /// the root's own UUID repeats.
    @discardableResult
    public mutating func restore(_ object: DatabaseObject, now: KDBXTimestamp) throws(DatabaseEditError) -> RestoredPlace {
        let previous: UUID? = switch object {
        case .entry(let uuid): entry(uuid)?.previousParentGroup
        case .group(let uuid): group(uuid)?.previousParentGroup
        }
        let problem = destinationProblem(previous)
        if canRestore(object), problem != nil, destinationProblem(root.uuid) != nil { throw .uuidInUse(root.uuid) }
        if canRestore(object), problem == .repeatedUUID {
            try move(object, to: root.uuid, now: now)
        } else {
            switch object {
            case .entry(let uuid): try restoreEntry(uuid, now: now)
            case .group(let uuid): try restoreGroup(uuid, now: now)
            }
        }
        return RestoredPlace(group: parent(of: object) ?? root.uuid, fallback: problem)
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

/// Why a group cannot take an object, whichever object it is.
public enum DestinationProblem: Equatable, Sendable {
    /// No group with this UUID in the tree, or none is named.
    case missing
    /// It is the recycle bin or inside it.
    case inRecycleBin
    /// More than one group has its UUID, or a group above it does: the object could land in another one, and could then not be
    /// told apart by an editor (`uneditableUUIDs`).
    case repeatedUUID
}

/// Where a restored object went.
public struct RestoredPlace: Equatable, Sendable {
    /// The UUID of the group that now holds it.
    public let group: UUID
    /// Nil: the group is the object's `PreviousParentGroup`. Otherwise it is the root, and this is what was wrong with the other.
    public let fallback: DestinationProblem?
}
