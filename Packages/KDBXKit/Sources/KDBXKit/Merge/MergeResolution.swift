// SPDX-License-Identifier: MPL-2.0
import Foundation

/// Where everything goes for a set of choices: which objects are in the merged vault, in which group, from which side.
struct MergeResolution {
    /// The place of an object in the merged vault.
    struct Place {
        var parent: MergeKey
        /// The version whose `Times/LocationChanged` and `PreviousParentGroup` it keeps, but for the two below.
        var side: MergeSide
        /// Set when the merge decided the place: the group it replaces.
        var previous: UUID?
        /// Set when the place is dated by the merge: later than this.
        var after: MergeTime?
    }

    /// The side taken for the content of each object both versions have.
    var taken: [MergeKey: MergeEngine.Choice] = [:]
    /// The user's choices for the settings.
    var settingSides: [MergeSetting: MergeSide] = [:]
    /// The place of every group and entry of the merged vault but the root.
    var places: [MergeKey: Place] = [:]
    /// The recycle bin a chosen deletion needs and no side has.
    var newBin: MergeKey?
    /// Objects deleted by choice, now in the bin or gone.
    var chosenDeletions: Set<MergeKey> = []
    /// Objects kept against their deletion on the other side; not the groups that only stay for what is in them.
    var kept: Set<MergeKey> = []
    /// Moves undone because they put groups inside each other, and the side whose place holds instead.
    var undone: [MergeKey: MergeSide] = [:]
    var histories: [MergeKey: MergeEngine.History] = [:]
    var changes: [MergeChange] = []
    /// Mine with the merged settings, before its tree is replaced.
    var settings: Database

    func contains(_ key: MergeKey) -> Bool { places[key] != nil }

    /// Gone, or put in the bin by the user's choice.
    func isDeleted(_ key: MergeKey) -> Bool {
        guard let place = places[key] else { return true }
        return chosenDeletions.contains(key) && place.previous != nil
    }
}

extension MergeEngine {
    func resolution(choices: [MergeConflictID: MergeSide], now: KDBXTimestamp = .init(secondsSinceYearOne: 0)) -> MergeResolution {
        var result = MergeResolution(settings: mine.database)
        for (id, side) in choices {
            if case .setting(let setting) = id.subject { result.settingSides[setting] = side }
        }
        mergeSettings(into: &result.settings, taking: result.settingSides, now: now)
        result.taken = Dictionary(uniqueKeysWithValues: contents.map { key, content in
            var content = content
            content.side = choices[.init(subject: key.subject, aspect: .content)] ?? content.side
            return (key, content)
        })
        let leaving = placeAll(choices, in: &result)
        let bin = bin(in: result)
        fold(into: bin, in: &result)
        breakCycles(chosen: choices, in: &result)
        remove(leaving, bin: bin, in: &result)
        for key in order where result.contains(key) {
            guard let taken = result.taken[key] else { continue }
            result.histories[key] = history(of: key, taken: taken, limits: result.settings.meta)
        }
        result.changes = changes(in: result)
        return result
    }

    // MARK: Steps

    /// Places every object, and returns those to delete: entries at once, groups once nothing is left in them.
    private func placeAll(_ choices: [MergeConflictID: MergeSide], in result: inout MergeResolution) -> Set<MergeKey> {
        var leaving = Set<MergeKey>()
        // Groups kept against their deletion: what they held stays with them.
        var kept = Set<MergeKey>()
        for key in order where key != mine.root {
            if let place = places[key] {
                result.places[key] = self.place(key, side: choices[.init(subject: key.subject, aspect: .place)] ?? place.side,
                                                decided: place.conflict != nil)
                continue
            }
            guard let side = onlySide(of: key), let parent = tree(side).nodes[key]?.parent else { continue }
            result.places[key] = MergeResolution.Place(parent: parent, side: side)
            switch deletions[key] {
            case .conflict:
                if choices[.init(subject: key.subject, aspect: .deletion)] == side.other {
                    leaving.insert(key)
                    result.chosenDeletions.insert(key)
                } else {
                    kept.insert(key)
                }
            case .clean:
                if kept.contains(parent) { kept.insert(key) } else { leaving.insert(key) }
            case .binned:
                kept.insert(key)
            case nil:
                break
            }
        }
        result.kept = kept
        return leaving
    }

    /// An object both versions have, where `side` has it. `decided`: the merge or the user chose between two moves.
    private func place(_ key: MergeKey, side: MergeSide, decided: Bool) -> MergeResolution.Place? {
        guard let node = tree(side).nodes[key], let other = tree(side.other).nodes[key], let parent = node.parent else { return nil }
        var place = MergeResolution.Place(parent: parent, side: side)
        guard parent != other.parent else { return place }
        let isLater = node.located > other.located
        if decided || !isLater { place.previous = other.parent?.uuid }
        if !isLater { place.after = other.located }
        return place
    }

    /// The bin of the merged vault, among the groups it has.
    private func bin(in result: MergeResolution) -> MergeKey? {
        guard let uuid = result.settings.meta.recycleBinUUID else { return nil }
        return [mine.bin, theirs.bin].compactMap { $0 }.first { $0.uuid == uuid && result.contains($0) }
    }

    /// Each side made its own bin: the one that is not the bin any more goes into it, or what was deleted would come back.
    private func fold(into bin: MergeKey?, in result: inout MergeResolution) {
        guard let bin else { return }
        for side in MergeSide.allCases {
            guard let other = tree(side).bin, other != bin, onlySide(of: other) == side, base?.nodes[other] == nil,
                  let place = result.places[other] else { continue }
            result.places[other] = .init(parent: bin, side: side, previous: place.parent.uuid, after: tree(side).nodes[other]?.located)
        }
    }

    /// Two moves, each fine on its side, can put groups inside each other, out of the tree. The earliest of them that the
    /// user did not choose is undone: the group goes back where the other side has it, or under the root when that does not
    /// help. KeePass 2.62 keeps the moves of the file that is open, or of the other one, by the order of the two (G36).
    private func breakCycles(chosen: [MergeConflictID: MergeSide], in result: inout MergeResolution) {
        var tried = Set<MergeKey>()
        // Each round breaks every ring there is; putting a group back can close another one, putting it under the root cannot.
        for round in 0... {
            let rings = rings(in: result)
            if rings.isEmpty { return }
            for ring in rings {
                guard let undone = ring.map({ Undoable($0, engine: self, result, chosen, canGoBack: round < 16 && !tried.contains($0)) })
                    .min(), let place = result.places[undone.key] else { continue }
                if undone.preference < 2, let parent = tree(place.side.other).nodes[undone.key]?.parent {
                    tried.insert(undone.key)
                    result.undone[undone.key] = place.side.other
                    result.places[undone.key] = .init(
                        parent: parent, side: place.side.other, previous: place.parent.uuid, after: undone.located)
                } else {
                    result.places[undone.key] = .init(
                        parent: mine.root, side: place.side, previous: place.parent.uuid, after: undone.located)
                }
            }
        }
    }

    /// A group of a ring, ordered by which move to undo first.
    private struct Undoable: Comparable {
        let key: MergeKey
        let located: MergeTime
        /// 0: the other side has it elsewhere. 1: so, but the user chose this place. 2: the root is the only other place.
        let preference: Int

        init(_ key: MergeKey, engine: MergeEngine, _ result: MergeResolution, _ chosen: [MergeConflictID: MergeSide], canGoBack: Bool) {
            self.key = key
            located = result.places[key].flatMap { engine.tree($0.side).nodes[key]?.located } ?? MergeTime(nil)
            let isChosen = chosen[.init(subject: key.subject, aspect: .place)] != nil
            preference = canGoBack && engine.places[key]?.differs == true ? isChosen ? 1 : 0 : 2
        }

        static func < (lhs: Self, rhs: Self) -> Bool {
            if lhs.preference != rhs.preference { return lhs.preference < rhs.preference }
            if lhs.located != rhs.located { return lhs.located < rhs.located }
            return (lhs.key.uuid.uuidString, lhs.key.occurrence) < (rhs.key.uuid.uuidString, rhs.key.occurrence)
        }
    }

    /// The groups that are their own ancestors, ring by ring.
    private func rings(in result: MergeResolution) -> [[MergeKey]] {
        var rings: [[MergeKey]] = []
        var done: Set<MergeKey> = [mine.root]
        for key in order {
            guard case .group = key.object, !done.contains(key) else { continue }
            var path: [MergeKey] = []
            var onPath: [MergeKey: Int] = [:]
            var next: MergeKey? = key
            while let current = next, !done.contains(current) {
                if let start = onPath[current] {
                    rings.append(Array(path[start...]))
                    break
                }
                onPath[current] = path.count
                path.append(current)
                next = result.places[current]?.parent
            }
            done.formUnion(path)
        }
        return rings
    }

    /// Removes the objects to delete, groups once empty. What the user chose to delete was edited, so it goes to the bin when
    /// the bin is on, as any deletion does (KDBX-NOTES G23).
    private func remove(_ leaving: Set<MergeKey>, bin: MergeKey?, in result: inout MergeResolution) {
        var leaving = leaving
        let bin = binForChosenDeletions(bin, in: &result)
        let isBinLeaving = bin.map { leaving.remove($0) != nil } ?? false
        var held: [MergeKey: Int] = [:]
        for place in result.places.values { held[place.parent, default: 0] += 1 }
        var pending = order.reversed().filter { key in
            guard leaving.contains(key) else { return false }
            if case .entry = key.object { return true }
            return held[key] == nil
        }
        func removePending() {
            while let key = pending.popLast() {
                guard let place = result.places[key] else { continue }
                if result.chosenDeletions.contains(key), let bin, key != bin {
                    result.places[key] = .init(parent: bin, side: place.side, previous: place.parent.uuid,
                                               after: tree(place.side).nodes[key]?.located)
                    held[bin, default: 0] += 1
                } else {
                    result.places[key] = nil
                }
                held[place.parent, default: 0] -= 1
                if held[place.parent] == 0, leaving.contains(place.parent) { pending.append(place.parent) }
            }
        }
        removePending()
        // Nothing went into the bin after all: it is not made, or goes if the other side deleted it.
        guard let bin, held[bin, default: 0] == 0, isBinLeaving || result.newBin != nil else { return }
        result.newBin = nil
        pending = [bin]
        removePending()
    }

    /// The bin for what the user chose to delete, made when there is none; nil when nothing was, or when the bin is off.
    private func binForChosenDeletions(_ bin: MergeKey?, in result: inout MergeResolution) -> MergeKey? {
        guard result.settings.meta.recycleBinEnabled != false, !result.chosenDeletions.isEmpty else { return nil }
        if let bin { return bin }
        result.newBin = newBin
        result.places[newBin] = .init(parent: mine.root, side: .mine)
        return newBin
    }

    // MARK: Changes

    /// The merged vault against each of the two versions.
    private func changes(in result: MergeResolution) -> [MergeChange] {
        var changes: [MergeChange] = settings.map { choice in
            MergeChange(subject: .setting(choice.setting), kind: .edited, from: result.settingSides[choice.setting] ?? choice.side)
        }
        for key in order where key != mine.root || contents[key]?.differs == true {
            func add(_ kind: MergeChange.Kind, _ side: MergeSide) {
                changes.append(MergeChange(subject: key.subject, kind: kind, from: side))
            }
            if let side = onlySide(of: key) {
                let isDeleted = result.isDeleted(key)
                add(isDeleted ? .deleted : .added, isDeleted ? side.other : side)
                // A bin put into the other side's.
                if !isDeleted, result.places[key]?.parent != tree(side).nodes[key]?.parent { add(.moved, side.other) }
                continue
            }
            let taken = result.taken[key]
            if let taken, taken.differs { add(.edited, taken.side) }
            for side in MergeSide.allCases where key != mine.root && result.places[key]?.parent != tree(side.other).nodes[key]?.parent {
                add(.moved, side)
            }
            guard let taken, let history = result.histories[key] else { continue }
            if history.isNew.mine, !taken.differs || taken.side == .mine { add(.history, .theirs) }
            if history.isNew.theirs, !taken.differs || taken.side == .theirs { add(.history, .mine) }
        }
        return changes
    }
}
