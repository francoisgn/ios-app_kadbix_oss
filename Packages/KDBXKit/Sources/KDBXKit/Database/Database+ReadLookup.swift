// SPDX-License-Identifier: MPL-2.0
import Foundation

// Reads over the whole tree, for screens (LOT-040 part 2, review of #211). A file may repeat a group's or an entry's
// UUID (the reader keeps it, KDBX-NOTES G4). The edit lookups (`entry(_:)`, `group(_:)`, through `TreeIndex`) index one
// object per UUID and skip the subtree of a second group with the same UUID; these reads see every object, and say
// which UUIDs an editor cannot resolve to one object.
extension Database {
    /// The first entry with this UUID in document order (a group's entries, then its subgroups), anywhere in the tree,
    /// also below a group whose UUID repeats; nil when none. For reading only: edits go through `entry(_:)`.
    public func firstEntry(_ uuid: UUID) -> Entry? {
        var pending = [root]
        while let group = pending.popLast() {
            if let entry = group.entries.first(where: { $0.uuid == uuid }) { return entry }
            pending.append(contentsOf: group.groups.reversed())
        }
        return nil
    }

    /// The UUIDs that more than one group, or more than one entry, of the tree has: an editor cannot tell which object
    /// such a UUID names, so it leaves them read-only. A group and an entry sharing a UUID are each one of their kind.
    public var repeatedUUIDs: Set<UUID> {
        var groups: Set<UUID> = []
        var entries: Set<UUID> = []
        var repeated: Set<UUID> = []
        var pending = [root]
        while let group = pending.popLast() {
            if !groups.insert(group.uuid).inserted { repeated.insert(group.uuid) }
            for entry in group.entries where !entries.insert(entry.uuid).inserted {
                repeated.insert(entry.uuid)
            }
            pending.append(contentsOf: group.groups.reversed())
        }
        return repeated
    }

    /// What an editor leaves read-only: `repeatedUUIDs`, and every group and entry below a group whose UUID repeats,
    /// below either copy. The edit lookups skip one copy's subtree, and which one is theirs to choose, so an edit there
    /// could miss its object or reach another. UUIDs of both kinds share one set: a group's UUID that is also an
    /// entry's makes both read-only, on the safe side.
    public var uneditableUUIDs: Set<UUID> {
        let repeated = repeatedUUIDs
        var uneditable = repeated
        var pending = [(group: root, below: false)]
        while let (group, below) = pending.popLast() {
            let blocked = below || repeated.contains(group.uuid)
            if blocked {
                uneditable.insert(group.uuid)
                uneditable.formUnion(group.entries.map(\.uuid))
            }
            pending.append(contentsOf: group.groups.reversed().map { (group: $0, below: blocked) })
        }
        return uneditable
    }
}
