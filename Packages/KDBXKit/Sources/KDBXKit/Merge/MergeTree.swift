// SPDX-License-Identifier: MPL-2.0
import Foundation

/// An object in both versions: its kind, its UUID and, in a malformed file that repeats the UUID, which one it is in
/// document order (KDBX-NOTES G4, G39).
struct MergeKey: Hashable {
    let object: DatabaseObject
    let occurrence: Int

    var uuid: UUID { object.uuid }
    var subject: MergeSubject { .object(object, occurrence: occurrence) }
}

/// One version of the vault, flat: what each group and entry is and where. Built without recursion.
struct MergeTree {
    struct Node {
        let parent: MergeKey?
        let entry: Entry?
        /// Without its entries and groups.
        let group: Group?
        /// The digest of what the user sees (`MergeDigester`).
        let content: [UInt8]
        var entries: [MergeKey] = []
        var groups: [MergeKey] = []

        var times: Times? { entry?.times ?? group?.times }
        var modified: MergeTime { MergeTime(times?.lastModification) }
        var located: MergeTime { MergeTime(times?.locationChanged) }
        var previousParent: UUID? { entry?.previousParentGroup ?? group?.previousParentGroup }
    }

    let database: Database
    let digester: MergeDigester
    let root: MergeKey
    /// Groups and entries in document order.
    private(set) var order: [MergeKey] = []
    private(set) var nodes: [MergeKey: Node] = [:]
    /// Every UUID of the tree.
    private(set) var uuids: Set<UUID> = []
    /// The latest deletion logged for each UUID.
    let deletions: [UUID: MergeTime]
    /// The recycle bin (never the root: KDBX-NOTES G24), and what is in it at any depth.
    private(set) var bin: MergeKey?
    private(set) var binned: Set<MergeKey> = []

    init(_ database: Database) {
        self.database = database
        digester = MergeDigester(database)
        root = MergeKey(object: .group(database.root.uuid), occurrence: 0)
        deletions = Dictionary(database.deletedObjects.map { ($0.uuid, MergeTime($0.deletionTime)) }, uniquingKeysWith: max)
        var seen: [DatabaseObject: Int] = [:]
        func key(_ object: DatabaseObject) -> MergeKey {
            defer { seen[object, default: 0] += 1 }
            return MergeKey(object: object, occurrence: seen[object, default: 0])
        }
        var pending: [(group: Group, parent: MergeKey?)] = [(database.root, nil)]
        while let (group, parent) = pending.popLast() {
            let own = key(.group(group.uuid))
            var shallow = group
            shallow.entries = []
            shallow.groups = []
            nodes[own] = Node(parent: parent, entry: nil, group: shallow, content: digester.content(of: shallow))
            order.append(own)
            if let parent { nodes[parent]?.groups.append(own) }
            for entry in group.entries {
                let child = key(.entry(entry.uuid))
                nodes[child] = Node(parent: own, entry: entry, group: nil, content: digester.content(of: entry))
                nodes[own]?.entries.append(child)
                order.append(child)
            }
            pending += group.groups.reversed().map { ($0, own) }
        }
        uuids = Set(order.map(\.uuid))
        if let uuid = database.meta.recycleBinUUID, uuid != zeroUUID, uuid != root.uuid {
            let candidate = MergeKey(object: .group(uuid), occurrence: 0)
            if nodes[candidate] != nil { bin = candidate }
        }
        guard let bin else { return }
        for key in order {
            if let parent = nodes[key]?.parent, parent == bin || binned.contains(parent) { binned.insert(key) }
        }
    }

    /// When the object was logged as deleted, if nothing in this version has its UUID any more.
    func deletion(of key: MergeKey) -> MergeTime? { uuids.contains(key.uuid) ? nil : deletions[key.uuid] }
}

/// The attachments of both versions in one pool: mine first, as they are, then those only theirs has. References move to it.
struct MergePool {
    private(set) var binaries: [InnerBinary]
    /// What a save drops when nothing refers to it any more (KDBX-NOTES G6): all that an entry of either side used.
    private(set) var released: Set<Int>
    private let mineCount: Int
    private var theirs: [Int] = []

    init(mine: MergeTree, theirs other: MergeTree) {
        binaries = mine.database.binaries
        mineCount = binaries.count
        released = mine.database.releasedBinaries
        Database.forEachGroup(mine.database.root) { released.formUnion(Database.binaryRefs($0.entries)) }
        var used = other.database.releasedBinaries
        Database.forEachGroup(other.database.root) { used.formUnion(Database.binaryRefs($0.entries)) }
        var known: [[UInt8]: Int] = [:]
        for index in binaries.indices.reversed() { known[[binaries[index].flags] + mine.digester.pool[index]] = index }
        for (index, binary) in other.database.binaries.enumerated() {
            let identity = [binary.flags] + other.digester.pool[index]
            if let same = known[identity] {
                theirs.append(same)
            } else {
                known[identity] = binaries.count
                theirs.append(binaries.count)
                if used.contains(index) { released.insert(binaries.count) }
                binaries.append(binary)
            }
        }
        released = released.filter { binaries.indices.contains($0) }
    }

    /// The entry with its references, and its history's, in this pool. A dangling one stays dangling, at the same distance
    /// past the end; a negative one is left as is (as in `compactPool`). `copies`: the same version elsewhere (`MergeVersion`),
    /// whose unknown content it takes in, at every level of its history. In one pass: a value in between, as deep as the file
    /// allows, would be freed on this thread's stack.
    func adopting(_ entry: Entry, from side: MergeSide, copies: [Entry] = []) -> Entry {
        var copies = copies.map(Self.items).filter { $0.contains(where: \.keepsUnknown) }.map { $0.makeIterator() }
        let refs = Database.binaryRefs([entry])
        guard !copies.isEmpty || refs.contains(where: { reference($0, from: side) != $0 }) else { return entry }
        return ImportContext.rewritingItems(entry) { item in
            for index in item.binaries.indices { item.binaries[index].ref = reference(item.binaries[index].ref, from: side) }
            for index in copies.indices {
                if let copy = copies[index].next() { item.mergeUnknown(from: copy, base: nil) }
            }
        }
    }

    /// The entry and its history at any depth, without their histories, in the order of `rewritingItems`.
    private static func items(_ entry: Entry) -> [Entry] {
        var items: [Entry] = [], pending = [entry]
        while var item = pending.popLast() {
            pending += item.history.reversed()
            item.history = []
            items.append(item)
        }
        return items
    }

    private func reference(_ ref: Int, from side: MergeSide) -> Int {
        let count = side == .mine ? mineCount : theirs.count
        if ref < 0 { return ref }
        if ref < count { return side == .mine ? ref : theirs[ref] }
        let (moved, overflow) = binaries.count.addingReportingOverflow(ref - count)
        return overflow ? .max : moved
    }
}
