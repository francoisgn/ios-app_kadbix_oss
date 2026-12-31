// SPDX-License-Identifier: MPL-2.0
import Foundation

// The import itself (#240): types and rules in DatabaseImport.swift, gaps in KDBX-NOTES G29. Walks are iterative: a
// tree, and a history item's own history, can be as deep as the file allows (see `Database.modify`).
extension Database {
    /// The source entries whose UUID a group or an entry of this vault already has, in source order, each UUID once
    /// (recycle bin aside), among the `selection` when one is given (`ImportOptions.selection`): what
    /// `ImportUUIDPolicy.ask` asks about. A selection `importEntries` refuses (empty, unknown or ambiguous) gives none.
    public func importConflicts(from source: Database, selection: Set<UUID>? = nil) -> [ImportConflict] {
        let tree = ImportSourceTree(source, only: nil, selection: selection)
        guard (try? tree.check(selection)) != nil else { return [] }
        return conflicts(with: tree.entries.map(\.entry), from: source)
    }

    /// Imports `source`'s groups and entries (its recycle bin aside) by `options`. Times, attachments (re-indexed in
    /// this pool, identical contents shared), custom icons, custom data and history come along. All or nothing: a
    /// refusal leaves the vault unchanged.
    @discardableResult
    public mutating func importEntries(
        from source: Database, options: ImportOptions, now: KDBXTimestamp
    ) throws(DatabaseImportError) -> ImportResult {
        if let sourceID = options.sourceIdentity, sourceID == options.targetIdentity { throw .sameFile }
        if options.uuidPolicy == .merge { throw .mergeUnavailable }
        var tree = ImportSourceTree(source, only: options.onlySourceEntries, selection: options.selection)
        try tree.check(options.selection)
        let dedicatedName: String?
        switch options.destination {
        case .dedicatedGroup(let name):
            guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw .emptyGroupName }
            dedicatedName = name
        case .group(let uuid):
            guard TreeIndex(root).groupPath(uuid) != nil else { throw .unknownGroup(uuid) }
            dedicatedName = nil
        case .rootKeepingFolders, .rootFlat:
            dedicatedName = nil
        }
        let conflicts = conflicts(with: tree.entries.map(\.entry), from: source)
        var skip = Set<UUID>()
        if options.uuidPolicy == .ask {
            let unresolved = conflicts.filter { options.resolutions[$0.uuid] == nil }
            guard unresolved.isEmpty else { throw .unresolvedConflicts(unresolved) }
            skip = Set(conflicts.filter { options.resolutions[$0.uuid] == .skip }.map(\.uuid))
        }
        // Checks done: nothing below throws.
        let skipped = tree.entries.map(\.entry.uuid).filter(skip.contains)
        tree.entries.removeAll { skip.contains($0.entry.uuid) }
        let added = addedNodes(of: tree, destination: options.destination)
        var context = ImportContext(target: self)
        // A retry (import.retry_uuid, 2026-12-19): every retried entry gets a new UUID, whatever became of its failed
        // copy (removed and logged as deleted, or missing from the re-read vault).
        context.reserve(options.onlySourceEntries ?? [])
        context.mapReferences(of: tree, addedGroups: added, from: source, into: &self)
        let imported = context.transform(&tree, addedGroups: added, from: source)
        let group = place(tree, destination: options.destination, dedicatedName: dedicatedName, context: &context, now: now)
        return ImportResult(group: group, entries: imported, skipped: skipped, recycleBinEntries: tree.binEntries,
                            sourceItems: tree.sourceEntries.map { entry in
                                ImportSourceItem(key: .entry(entry.uuid), content: source.digest(of: entry, includingUUID: false).bytes)
                            })
    }

    /// Imports flat records (CSV, text) by `options`: each becomes an entry with a new UUID and times `now`; folders
    /// by `groupPath` unless `.rootFlat`. The UUID policy, resolutions and `onlySourceEntries` do not apply (every
    /// record gets a new UUID); to retry, pass the records again.
    @discardableResult
    public mutating func importRecords(
        _ records: [FlatRecord], options: ImportOptions, now: KDBXTimestamp
    ) throws(DatabaseImportError) -> ImportResult {
        var root = Group(uuid: UUID())
        var recordOf: [UUID: Int] = [:]
        for (index, record) in records.enumerated() {
            var entry = Entry(uuid: UUID(), fields: record.fields)
            entry.times = Self.filled(nil, now: now)
            recordOf[entry.uuid] = index
            var path: [Int] = []
            // Flat: record order, folders ignored.
            for name in options.destination == .rootFlat ? [] : record.groupPath {
                let children = group(at: path, in: root).groups
                if let existing = children.firstIndex(where: { $0.name == name }) {
                    path.append(existing)
                } else {
                    var created = Group(uuid: UUID(), name: name)
                    created.times = Self.filled(nil, now: now)
                    Self.modify(&root, path: path[...]) { $0.groups.append(created) }
                    path.append(children.count)
                }
            }
            Self.modify(&root, path: path[...]) { $0.entries.append(entry) }
        }
        let source = Database(formatVersion: formatVersion, meta: Meta(), root: root, deletedObjects: [], binaries: [],
                              unknown: UnknownXML(), saveSettings: nil)
        let flatOptions = ImportOptions(destination: options.destination, sourceIdentity: options.sourceIdentity,
                                        targetIdentity: options.targetIdentity)
        let result = try importEntries(from: source, options: flatOptions, now: now)
        let entries = result.entries.map { imported in
            let index = recordOf[imported.sourceUUID]
            let fields = index.map { records[$0].fields } ?? []
            return ImportedEntry(sourceUUID: imported.sourceUUID, uuid: imported.uuid, recordIndex: index, expected: nil,
                                 flat: (Set(fields.map(\.key)), Self.flatDigest(of: fields)))
        }
        return ImportResult(group: result.group, entries: entries, skipped: [], recycleBinEntries: [],
                            sourceItems: records.enumerated().map { index, record in
                                ImportSourceItem(key: .record(index), content: Self.flatDigest(of: record.fields))
                            })
    }

    // MARK: Steps

    private func group(at path: [Int], in root: Group) -> Group {
        var group = root
        for index in path { group = group.groups[index] }
        return group
    }

    /// The conflicts of these source entries with the vault's live groups and entries, each UUID once.
    private func conflicts(with entries: [Entry], from source: Database) -> [ImportConflict] {
        let live = liveUUIDs
        var seen = Set<UUID>()
        return entries.compactMap { entry in
            guard live.contains(entry.uuid), seen.insert(entry.uuid).inserted else { return nil }
            let identical = firstEntry(entry.uuid).map { digest(of: $0) == source.digest(of: entry) } ?? false
            return ImportConflict(uuid: entry.uuid, isIdentical: identical)
        }
    }

    /// The custom icon UUIDs the groups, entries and history items refer to, dangling ones included.
    var usedIcons: Set<UUID> {
        var used = Set<UUID>()
        Self.forEachGroup(root) { group in
            if let icon = group.customIconUUID { used.insert(icon) }
            Self.forEachItem(group.entries) { item in
                if let icon = item.customIconUUID { used.insert(icon) }
            }
        }
        return used
    }

    /// Every group and entry UUID of the tree, below a repeated group too (`TreeIndex` skips that subtree).
    var liveUUIDs: Set<UUID> {
        var uuids = Set<UUID>()
        Self.forEachGroup(root) { group in
            uuids.insert(group.uuid)
            uuids.formUnion(group.entries.map(\.uuid))
        }
        return uuids
    }

    /// The nodes of `tree` that `destination` adds to the vault as groups, in document order: not the source root, not a
    /// folder merged by name, none when flat. Only they take a UUID and an icon (#269).
    private func addedNodes(of tree: ImportSourceTree, destination: ImportDestination) -> [Int] {
        let path: [Int]
        switch destination {
        case .rootFlat: return []
        case .dedicatedGroup: return tree.keptNodes.filter { $0 != 0 }
        case .rootKeepingFolders: path = []
        case .group(let uuid): path = TreeIndex(root).groupPath(uuid) ?? []
        }
        // A dry run of the placement, on a copy, says which folders merge. The groups it adds there get UUIDs of no
        // vault object, as the real ones will: none can then pass for the recycle bin.
        var shadow = tree
        for node in shadow.nodes.indices { shadow.nodes[node].group.uuid = UUID() }
        var vault = self
        let merged = vault.keepingFolders(shadow, at: path)
        return tree.keptNodes.filter { $0 != 0 && !merged.contains($0) }
    }

    /// Puts the transformed tree in place; returns the group that received it.
    private mutating func place(
        _ tree: ImportSourceTree, destination: ImportDestination, dedicatedName: String?, context: inout ImportContext,
        now: KDBXTimestamp
    ) -> UUID {
        switch destination {
        case .rootFlat:
            root.entries += tree.nodes.flatMap(\.entries)
            return root.uuid
        case .dedicatedGroup:
            let names = Set(root.groups.map(\.name))
            let base = dedicatedName ?? ""
            var name = base
            var suffix = 2
            while names.contains(name) {
                name = base + " (" + String(suffix) + ")"
                suffix += 1
            }
            var top = Group(uuid: context.fresh(UUID()), name: name)
            top.times = Self.filled(nil, now: now)
            top.entries = tree.nodes[0].entries
            top.groups = tree.children(of: 0).map { tree.assembled($0) }
            root.groups.append(top)
            return top.uuid
        case .rootKeepingFolders:
            keepingFolders(tree, at: [])
            return root.uuid
        case .group(let uuid):
            keepingFolders(tree, at: TreeIndex(root).groupPath(uuid) ?? [])
            return uuid
        }
    }

    /// Source groups into the first same-name group at the same place (never the recycle bin), or added there.
    /// Returns the nodes merged into a group that was already there.
    @discardableResult
    private mutating func keepingFolders(_ tree: ImportSourceTree, at path: [Int]) -> Set<Int> {
        var merged = Set<Int>()
        let bin = binUUID(TreeIndex(root))
        var pending: [(node: Int, path: [Int])] = [(0, path)]
        while let (node, path) = pending.popLast() {
            let entries = tree.nodes[node].entries
            var matched: [(node: Int, path: [Int])] = []
            var added: [Group] = []
            let existing = group(at: path)
            for child in tree.children(of: node) {
                let name = tree.nodes[child].group.name
                if let index = existing.groups.firstIndex(where: { $0.name == name && $0.uuid != bin }) {
                    matched.append((child, path + [index]))
                    merged.insert(child)
                } else {
                    added.append(tree.assembled(child))
                }
            }
            Self.modify(&root, path: path[...]) { group in
                group.entries += entries
                group.groups += added
            }
            pending += matched.reversed()
        }
        return merged
    }
}

/// The state of one import: UUIDs taken in the vault, and the source's pool binaries and custom icons mapped into it.
struct ImportContext {
    /// Live group and entry UUIDs of the vault, the UUIDs it logged as deleted, its `RecycleBinUUID`, the zero UUID, those
    /// reserved for a retry (`reserve`), and those given so far.
    private var taken: Set<UUID>
    private var binaryMap: [Int: Int] = [:]
    /// Source custom icon UUID → the vault's; nil: the reference is dropped (dangling, and its UUID names another icon).
    private var iconMap: [UUID: UUID?] = [:]

    init(target: Database) {
        taken = target.liveUUIDs.union(target.deletedObjects.map(\.uuid))
        taken.insert(zeroUUID)
        // It may name no group (G24): an imported one with that UUID would become the bin, and be emptied with it (#252).
        if let bin = target.meta.recycleBinUUID { taken.insert(bin) }
    }

    /// Marks `uuids` as taken: an entry carrying one gets a new UUID.
    mutating func reserve(_ uuids: Set<UUID>) { taken.formUnion(uuids) }

    /// `uuid` when no object of the vault has it, was logged as deleted, is reserved for a retry or was given before;
    /// otherwise a new one.
    mutating func fresh(_ uuid: UUID) -> UUID {
        var given = uuid
        while !taken.insert(given).inserted { given = UUID() }
        return given
    }

    /// Adds to the vault the pool binaries and custom icons the imported entries and the added groups use.
    mutating func mapReferences(
        of tree: ImportSourceTree, addedGroups: [Int], from source: Database, into target: inout Database
    ) {
        var icons = Set(addedGroups.compactMap { tree.nodes[$0].group.customIconUUID })
        Database.forEachItem(tree.nodes.flatMap(\.entries)) { item in
            if let icon = item.customIconUUID { icons.insert(icon) }
            for binary in item.binaries where binaryMap[binary.ref] == nil && source.binaries.indices.contains(binary.ref) {
                let pooled = source.binaries[binary.ref]
                binaryMap[binary.ref] = target.attachmentReference(pooled.content, flags: pooled.flags)
            }
        }
        // In `Meta/CustomIcons` order, then the dangling ones: the vault's icon list grows in a stable order.
        let listed = source.meta.customIcons.map(\.uuid).filter { icons.remove($0) != nil }
        let ordered = listed + icons.sorted { $0.uuidString < $1.uuidString }
        // Taken before any icon is added: an import must not give a vault object the image of its dangling reference.
        let usedByVault = listed.isEmpty ? [] : target.usedIcons
        for uuid in ordered where uuid != zeroUUID {
            iconMap[uuid] = Self.mappedIcon(uuid, from: source, into: &target, usedByVault: usedByVault)
        }
    }

    private static func mappedIcon(
        _ uuid: UUID, from source: Database, into target: inout Database, usedByVault: Set<UUID>
    ) -> UUID? {
        let inTarget = target.meta.customIcons.contains { $0.uuid == uuid }
        guard var icon = source.meta.customIcons.first(where: { $0.uuid == uuid }) else { return inTarget ? nil : uuid }
        if let same = target.meta.customIcons.first(where: { $0.data == icon.data }) { return same.uuid }
        if inTarget || usedByVault.contains(uuid) { icon.uuid = UUID() }
        target.meta.customIcons.append(icon)
        return icon.uuid
    }

    /// Gives the tree's added groups and its entries their UUIDs in the vault and their mapped references; returns the
    /// imported entries in document order.
    mutating func transform(
        _ tree: inout ImportSourceTree, addedGroups: [Int], from source: Database
    ) -> [ImportedEntry] {
        var imported: [ImportedEntry] = []
        let added = Set(addedGroups)
        // Kept nodes only: a group left out, or not added, takes no UUID from a copied object.
        for node in tree.keptNodes {
            if added.contains(node) {
                tree.nodes[node].group.uuid = fresh(tree.nodes[node].group.uuid)
                tree.nodes[node].group.customIconUUID = mapped(icon: tree.nodes[node].group.customIconUUID)
            }
            tree.nodes[node].entries = tree.nodes[node].entries.map { entry in
                let uuid = fresh(entry.uuid)
                imported.append(ImportedEntry(sourceUUID: entry.uuid, uuid: uuid, recordIndex: nil,
                                              expected: source.digest(of: entry, includingUUID: false), flat: nil))
                return Self.rewritingItems(entry) { item in
                    item.uuid = uuid // a history item has its entry's UUID (XSD `KUuid`)
                    item.customIconUUID = mapped(icon: item.customIconUUID)
                    item.binaries = item.binaries.compactMap { binary in
                        binaryMap[binary.ref].map { EntryBinary(key: binary.key, ref: $0, unknown: binary.unknown) }
                    }
                }
            }
        }
        return imported
    }

    private func mapped(icon: UUID?) -> UUID? {
        guard let icon, icon != zeroUUID else { return icon }
        return iconMap[icon] ?? icon
    }

    /// `entry` with `body` applied to it and to every history item below it, at any depth, without recursion.
    static func rewritingItems(_ entry: Entry, _ body: (inout Entry) -> Void) -> Entry {
        var items: [(entry: Entry, parent: Int?)] = []
        var pending: [(entry: Entry, parent: Int?)] = [(entry, nil)]
        while let (item, parent) = pending.popLast() {
            var own = item
            own.history = []
            body(&own)
            items.append((own, parent))
            pending += item.history.reversed().map { ($0, items.count - 1) }
        }
        // Children come after their parent: in reverse, each item is complete when it joins its parent, last one
        // first: turned round at the end (inserting at the front would cost the square of a history's length).
        for index in items.indices.reversed() {
            items[index].entry.history.reverse()
            guard let parent = items[index].parent else { continue }
            items[parent].entry.history.append(items[index].entry)
        }
        return items[0].entry
    }
}
