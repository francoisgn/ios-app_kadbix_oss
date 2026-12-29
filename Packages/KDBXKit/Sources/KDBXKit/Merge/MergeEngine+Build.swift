// SPDX-License-Identifier: MPL-2.0
import Foundation

extension MergeEngine {
    /// The merged vault for these choices.
    func merged(
        choices: [MergeConflictID: MergeSide], conflicts: [MergeConflict], recycleBinName: String, now: KDBXTimestamp
    ) -> MergeResult {
        let resolution = resolution(choices: choices, now: now)
        var database = resolution.settings
        (database.binaries, database.releasedBinaries) = (pool.binaries, pool.released)
        database.root = assembled(resolution, recycleBinName: recycleBinName, now: now)
        if let bin = resolution.newBin {
            (database.meta.recycleBinUUID, database.meta.recycleBinChanged) = (bin.uuid, now)
        }
        mergeIcons(into: &database, taking: resolution.settingSides, now: now)
        database.deletedObjects = deletedObjects(resolution, live: database, now: now)
        let resolved = conflicts.map { ($0.id, side(taken: $0, in: resolution)) }
        return MergeResult(database: database, summary: MergeSummary(
            changes: resolution.changes, resolved: Dictionary(uniqueKeysWithValues: resolved)))
    }

    /// The side a conflict was settled for: not the one chosen when a choice could not be followed (a group to delete that
    /// something kept is in, a move that another choice makes impossible).
    private func side(taken conflict: MergeConflict, in resolution: MergeResolution) -> MergeSide {
        guard let key = key(conflict.subject) else {
            guard case .setting(let setting) = conflict.subject else { return conflict.suggested }
            return resolution.settingSides[setting] ?? conflict.suggested
        }
        switch conflict.id.aspect {
        case .content: return resolution.taken[key]?.side ?? conflict.suggested
        case .place: return resolution.places[key]?.side ?? conflict.suggested
        case .deletion:
            guard let side = onlySide(of: key) else { return conflict.suggested }
            return resolution.isDeleted(key) ? side.other : side
        }
    }

    /// The rows of both sides, but for what is in the merged vault: a row would let the next merge, or KeePass, delete it
    /// (KDBX-NOTES G27).
    private func deletedObjects(_ resolution: MergeResolution, live database: Database, now: KDBXTimestamp) -> [DeletedObject] {
        let live = database.liveUUIDs.union(database.meta.customIcons.map(\.uuid))
        let before = Self.onePerObject(base?.database.deletedObjects ?? [])
        var rows = Self.onePerObject(
            Self.onePerObject(mine.database.deletedObjects) + Self.onePerObject(theirs.database.deletedObjects),
            base: Dictionary(uniqueKeysWithValues: before.map { ($0.uuid, $0.unknown) })
        ).filter { !live.contains($0.uuid) }
        let indexes = Dictionary(uniqueKeysWithValues: rows.indices.map { (rows[$0].uuid, $0) })
        // Later than the edit the user gave up, and never earlier than it was.
        for key in resolution.chosenDeletions {
            guard let index = indexes[key.uuid], let node = mine.nodes[key] ?? theirs.nodes[key] else { continue }
            let time = node.modified.next(now: now)
            rows[index].deletionTime = rows[index].deletionTime.map { max($0, time) } ?? time
        }
        return rows
    }

    /// Each UUID once, at its first place, with its latest time and the unknown content of all its rows.
    private static func onePerObject(_ all: [DeletedObject], base: [UUID: UnknownXML] = [:]) -> [DeletedObject] {
        let copies = Dictionary(grouping: all, by: \.uuid)
        return Database.firstOccurrences(all.map(\.uuid)).compactMap { uuid in
            guard var rows = copies[uuid], rows.count > 1 else { return copies[uuid]?.first }
            // The first of the latest.
            let latest = rows.indices.reduce(0) { MergeTime(rows[$1].deletionTime) > MergeTime(rows[$0].deletionTime) ? $1 : $0 }
            var row = rows.remove(at: latest)
            row.unknown.merge(rows.map(\.unknown), base: base[uuid])
            return row
        }
    }

    // MARK: Tree

    /// The merged tree, built from the bottom up, without recursion.
    private func assembled(_ resolution: MergeResolution, recycleBinName: String, now: KDBXTimestamp) -> Group {
        var children: [MergeKey: (entries: [MergeKey], groups: [MergeKey])] = [:]
        for key in order + [resolution.newBin].compactMap({ $0 }) {
            guard let parent = resolution.places[key]?.parent else { continue }
            if case .entry = key.object {
                children[parent, default: ([], [])].entries.append(key)
            } else {
                children[parent, default: ([], [])].groups.append(key)
            }
        }
        var topDown: [MergeKey] = []
        var pending = [mine.root]
        while let group = pending.popLast() {
            topDown.append(group)
            guard let held = children[group] else { continue }
            let groups = ordered(held.groups, in: group, \.groups)
            children[group] = (ordered(held.entries, in: group, \.entries), groups)
            pending += groups
        }
        var built: [MergeKey: Group] = [:]
        for key in topDown.reversed() {
            var group: Group
            if key == resolution.newBin {
                group = Group(uuid: key.uuid, name: recycleBinName)
                group.times = Database.filled(nil, now: now)
            } else {
                group = self.group(key, resolution, now: now) ?? Group(uuid: key.uuid)
            }
            group.entries = children[key]?.entries.compactMap { entry($0, resolution, now: now) } ?? []
            group.groups = children[key]?.groups.compactMap { built.removeValue(forKey: $0) } ?? []
            built[key] = group
        }
        return built[mine.root] ?? mine.database.root
    }

    /// The order of a group's objects ("the order matters", XSD `TGroup`): mine, unless only theirs changed it since the
    /// base; what only the other side has comes after the object it follows there.
    private func ordered(_ present: [MergeKey], in group: MergeKey, _ list: (MergeTree.Node) -> [MergeKey]) -> [MergeKey] {
        guard present.count > 1 else { return present }
        let lists = [mine, theirs].map { $0.nodes[group].map(list) ?? [] }
        let common = Set(lists[0]).intersection(lists[1])
        var lead = 0
        if let before = base?.nodes[group].map(list) {
            let shared = common.intersection(before)
            let orders = [lists[0], lists[1], before].map { $0.filter(shared.contains) }
            if orders[0] == orders[2], orders[1] != orders[2] { lead = 1 }
        }
        let all = Set(present), first = lists[lead].filter(all.contains)
        let placed = Set(first)
        var following: [MergeKey?: [MergeKey]] = [:]
        var previous: MergeKey?
        for key in lists[1 - lead] where all.contains(key) {
            if placed.contains(key) { previous = key } else { following[previous, default: []].append(key) }
        }
        var result = following[nil] ?? []
        for key in first { result += [key] + (following[key] ?? []) }
        let done = Set(result)
        return result + present.filter { !done.contains($0) }
    }

    // MARK: Objects

    private func entry(_ key: MergeKey, _ resolution: MergeResolution, now: KDBXTimestamp) -> Entry? {
        let side = resolution.taken[key]?.side ?? onlySide(of: key) ?? .mine
        guard var entry = tree(side).nodes[key]?.entry else { return nil }
        let history = resolution.histories[key]
        if history != nil { entry.history = [] }
        entry = pool.adopting(entry, from: side)
        if let history { entry.history = history.items.map { pool.adopting($0.entry, from: $0.side, copies: $0.copies) } }
        if let other = tree(side.other).nodes[key]?.entry { entry.mergeUnknown(from: [other], base: base?.nodes[key]?.entry) }
        if let place = resolution.places[key] {
            entry.previousParentGroup = place.previous ?? tree(place.side).nodes[key]?.previousParent
        }
        entry.times = times(key, entry.times, taken: side, resolution, now: now)
        return entry
    }

    private func group(_ key: MergeKey, _ resolution: MergeResolution, now: KDBXTimestamp) -> Group? {
        let side = resolution.taken[key]?.side ?? onlySide(of: key) ?? .mine
        guard var group = tree(side).nodes[key]?.group else { return nil }
        if let other = tree(side.other).nodes[key]?.group { group.mergeUnknown(from: other, base: base?.nodes[key]?.group) }
        if let shown = mine.nodes[key]?.group {
            // What is unfolded and scrolled to is this device's.
            (group.isExpanded, group.lastTopVisibleEntry) = (shown.isExpanded, shown.lastTopVisibleEntry)
        }
        if let place = resolution.places[key] {
            group.previousParentGroup = place.previous ?? tree(place.side).nodes[key]?.previousParent
        }
        group.times = times(key, group.times, taken: side, resolution, now: now)
        return group
    }

    /// The times of the side taken; the location's from the side whose place it has; the latest access and the highest usage.
    /// A version that replaces a later one, or that was kept against a later deletion, is dated by the merge: an app that
    /// only looks at the time, as KeePass does, then keeps it too.
    private func times(
        _ key: MergeKey, _ own: Times?, taken side: MergeSide, _ resolution: MergeResolution, now: KDBXTimestamp
    ) -> Times? {
        let node = tree(side).nodes[key], other = tree(side.other).nodes[key]
        var times = own ?? Times()
        if let theirs = other?.times {
            times.lastAccess = [times.lastAccess, theirs.lastAccess].compactMap { $0 }.max()
            times.usageCount = [times.usageCount, theirs.usageCount].compactMap { $0 }.max()
        }
        let modified = node?.modified ?? MergeTime(nil)
        if let other, contents[key]?.differs == true {
            if modified <= other.modified { times.lastModification = other.modified.next(now: now) }
        } else if resolution.kept.contains(key), let deleted = tree(side.other).deletion(of: key), deleted >= modified {
            times.lastModification = deleted.next(now: now)
        }
        if let place = resolution.places[key] {
            times.locationChanged = place.after?.next(now: now) ?? tree(place.side).nodes[key]?.times?.locationChanged
        }
        return own == nil && times.isEmpty ? nil : times
    }
}

private extension Times {
    var isEmpty: Bool {
        [creation, lastModification, lastAccess, expiry, locationChanged].allSatisfy { $0 == nil }
            && expires == nil && usageCount == nil && unknown.isEmpty
    }
}
