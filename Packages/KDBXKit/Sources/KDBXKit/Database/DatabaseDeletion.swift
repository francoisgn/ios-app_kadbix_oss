// SPDX-License-Identifier: MPL-2.0
import Foundation

// What a delete does, worked out before it is done, for the screens that say it and ask first (#299). The edits are
// LOT-014's (`deleteEntry`, `deleteGroup`, `emptyRecycleBin`), which also hold the rules of the bin.

/// What the user deletes.
public enum DeletionTarget: Hashable, Sendable {
    case object(DatabaseObject)
    /// Everything in the recycle bin; the bin stays.
    case binContents
}

/// What a delete does, and to how much.
public struct Deletion: Equatable, Sendable {
    /// To the recycle bin, or for good.
    public let outcome: DeletionOutcome
    /// It was in the recycle bin already. False for what goes for good because the bin is off.
    public let isInBin: Bool
    /// The entries that go, the deleted one included.
    public let entries: Int
    /// The groups that go with the deleted group or with the bin's contents; the deleted group is not counted.
    public let groups: Int
}

/// Why nothing is deleted; the database is unchanged.
public enum DeletionRefusal: Error, Equatable, Sendable, CaseIterable {
    /// Not in the tree; for the bin's contents, there is no bin.
    case missing
    case topGroup
    /// The recycle bin itself: it is emptied instead.
    case recycleBin
    /// A group that holds the recycle bin: the bin cannot go into itself.
    case holdsRecycleBin
    /// Another object has its UUID, or a group above it shares one (`uneditableUUIDs`): the other one could go instead.
    case repeatedUUID
    /// It would go for good with an object whose UUID repeats: a screen shows one object for both, so the user cannot have
    /// seen what is lost.
    case repeatedUUIDInside
    /// Another group has the bin's UUID: what goes there could not be told apart, nor restored.
    case repeatedBin
}

extension Database {
    /// What `delete` would do now; throws why it would do nothing.
    public func deletion(of target: DeletionTarget) throws(DeletionRefusal) -> Deletion {
        let index = TreeIndex(root)
        let uneditable = uneditableUUIDs
        let bin = binUUID(index)
        let outcome: DeletionOutcome
        let isInBin: Bool
        let content: Content
        switch target {
        case .binContents:
            guard let bin, let path = index.groupPath(bin) else { throw .missing }
            if uneditable.contains(bin) { throw .repeatedBin }
            (outcome, isInBin) = (.deleted, true)
            content = self.content(of: group(at: path))
        case .object(let object):
            let parent = try deletableParent(of: object, index: index, uneditable: uneditable)
            outcome = recycles(index: index, parentPath: parent) ? .recycled : .deleted
            if outcome == .recycled, let bin, uneditable.contains(bin) { throw .repeatedBin }
            isInBin = canRestore(object)
            content = self.content(of: object)
        }
        if outcome == .deleted, !uneditable.isDisjoint(with: content.uuids) { throw .repeatedUUIDInside }
        return Deletion(outcome: outcome, isInBin: isInBin, entries: content.entries, groups: content.groups)
    }

    /// Deletes the target: to the recycle bin when it is on and does not hold it yet (created with `recycleBinName` when there
    /// is none), otherwise for good. Returns what was done.
    @discardableResult
    public mutating func delete(
        _ target: DeletionTarget, recycleBinName: String, now: KDBXTimestamp
    ) throws(DeletionRefusal) -> Deletion {
        let deletion = try deletion(of: target)
        do throws(DatabaseEditError) {
            switch target {
            case .binContents: emptyRecycleBin(now: now)
            case .object(.entry(let uuid)): try deleteEntry(uuid, recycleBinName: recycleBinName, now: now)
            case .object(.group(let uuid)): try deleteGroup(uuid, recycleBinName: recycleBinName, now: now)
            }
        } catch {
            // Checked by `deletion(of:)`: what the edits refuse was refused there.
            throw .missing
        }
        return deletion
    }

    /// The path of the group that holds the object, once nothing keeps the object where it is.
    private func deletableParent(
        of object: DatabaseObject, index: TreeIndex, uneditable: Set<UUID>
    ) throws(DeletionRefusal) -> [Int] {
        if object == .group(root.uuid) { throw .topGroup }
        // Before the lookup: the index skips what is below the second group with one UUID, and would call it missing.
        if uneditable.contains(object.uuid) { throw .repeatedUUID }
        switch object {
        case .entry(let uuid):
            guard let location = index.entryLocation(uuid) else { throw .missing }
            return location.group
        case .group(let uuid):
            guard let path = index.groupPath(uuid) else { throw .missing }
            if let refusal = deletionRefusal(ofGroupAt: path, index: index) { throw refusal }
            return path.dropLast()
        }
    }

    /// What goes with a deleted object.
    private struct Content {
        var entries = 0
        var groups = 0
        /// Of what is inside a group; an entry's own UUID was checked with the object.
        var uuids: Set<UUID> = []
    }

    private func content(of object: DatabaseObject) -> Content {
        switch object {
        case .entry: Content(entries: 1)
        case .group(let uuid): group(uuid).map(content) ?? Content()
        }
    }

    private func content(of group: Group) -> Content {
        var content = Content()
        Self.forEachGroup(group) { next in
            content.entries += next.entries.count
            content.groups += next.groups.count
            content.uuids.formUnion(next.entries.map(\.uuid))
            content.uuids.formUnion(next.groups.map(\.uuid))
        }
        return content
    }
}
