// SPDX-License-Identifier: MPL-2.0
import Foundation

/// The structure a save must give back (ADR 0004 "decrypt and verify the new bytes in memory", lesson K6): the
/// UUIDs of the groups, entries and history items in tree order, each item's field and attachment names and history
/// count, the deleted objects and the custom icons. The read-back compares the census of the file it parsed with the
/// census of the model it saved: a writer that drops or reorders anything here fails the save. Values are not
/// compared: the read-back already checks that the file decrypts to the exact payload the writer produced.
struct DatabaseCensus: Equatable {
    /// An entry or a history item.
    struct Item: Equatable {
        let uuid: UUID
        let fieldKeys: [String]
        let binaryKeys: [String]
        let historyCount: Int
    }

    /// Every group, root included, in walk order.
    let groups: [UUID]
    /// Every entry and history item (a history item's own history included), in walk order.
    let items: [Item]
    let deletedObjects: [UUID]
    let customIcons: [UUID]

    /// Counts `database` without recursion (a deep tree must not overflow a 512 KiB stack).
    init(_ database: Database) {
        var groups: [UUID] = []
        var items: [Item] = []
        Database.forEachGroup(database.root) { group in
            groups.append(group.uuid)
            Database.forEachItem(group.entries) { entry in
                items.append(Item(
                    uuid: entry.uuid, fieldKeys: entry.fields.map(\.key), binaryKeys: entry.binaries.map(\.key),
                    historyCount: entry.history.count))
            }
        }
        self.groups = groups
        self.items = items
        deletedObjects = database.deletedObjects.map(\.uuid)
        customIcons = database.meta.customIcons.map(\.uuid)
    }
}
