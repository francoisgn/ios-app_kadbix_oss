// SPDX-License-Identifier: MPL-2.0
import Foundation

/// Compares two versions of a vault and decides, for each group, entry and setting, which one the merge takes and whether
/// that is a question for the user. Rules and sources: docs/lots/LOT-016-merge-engine.md, KDBX-NOTES G35-G39.
struct MergeEngine: Sendable {
    /// The side a merge takes for one aspect of an object or a setting that both versions have.
    struct Choice {
        var side: MergeSide
        /// Nil: no question.
        var conflict: MergeConflict.Kind?
        /// False when both versions are the same.
        var differs = true
    }

    /// An object only one side has, and that the other side logged as deleted.
    enum Deletion {
        /// Nothing changed it since the base: it goes.
        case clean
        /// The side that has it changed it, or may have.
        case conflict
        /// Deleted on both sides, but only put in the bin on this one: it stays where it can be restored.
        case binned
    }

    let mine: MergeTree
    let theirs: MergeTree
    let base: MergeTree?
    let pool: MergePool
    /// Every object of both versions: mine in document order, then those only theirs has.
    let order: [MergeKey]
    private(set) var contents: [MergeKey: Choice] = [:]
    private(set) var places: [MergeKey: Choice] = [:]
    private(set) var deletions: [MergeKey: Deletion] = [:]
    let settings: [SettingChoice]
    /// Each version's settings, with the unknown content of the other's.
    private let metas: (mine: Meta, theirs: Meta)
    /// The bin to make if a chosen deletion needs one: one UUID per plan, so that the same choices give the same vault.
    let newBin = MergeKey(object: .group(UUID()), occurrence: 0)

    init(mine: Database, theirs: Database, base: Database?) {
        self.mine = MergeTree(mine)
        self.theirs = MergeTree(theirs)
        self.base = base.map(MergeTree.init)
        pool = MergePool(mine: self.mine, theirs: self.theirs)
        let known = self.mine.nodes
        order = self.mine.order + self.theirs.order.filter { known[$0] == nil }
        settings = Self.settings(mine: mine, theirs: theirs, base: base)
        metas = (mine: mine.meta.mergingUnknown(from: theirs.meta, base: base?.meta),
                 theirs: theirs.meta.mergingUnknown(from: mine.meta, base: base?.meta))
        for key in order {
            if let mine = self.mine.nodes[key], let theirs = self.theirs.nodes[key] {
                contents[key] = content(mine, theirs, base: self.base?.nodes[key])
                places[key] = place(mine, theirs, base: self.base?.nodes[key])
            } else {
                deletions[key] = deletion(of: key)
            }
        }
        askBeforeRecycling()
    }

    func tree(_ side: MergeSide) -> MergeTree { side == .mine ? mine : theirs }
    func meta(_ side: MergeSide) -> Meta { side == .mine ? metas.mine : metas.theirs }

    func key(_ subject: MergeSubject) -> MergeKey? {
        guard case .object(let object, let occurrence) = subject else { return nil }
        return MergeKey(object: object, occurrence: occurrence)
    }

    /// The only side that has the object; nil when both do.
    func onlySide(of key: MergeKey) -> MergeSide? {
        if mine.nodes[key] == nil { return .theirs }
        return theirs.nodes[key] == nil ? .mine : nil
    }

    // MARK: Decisions

    /// What changed since the base decides. Mine differs from the base by the user's own edits; theirs may also be an older
    /// copy a storage service brought back, so its change counts only when it is dated later. Both changed, or no base: a
    /// question, and the latest is suggested ("KeePass uses the latest version of the entry based on the last modification
    /// time", https://keepass.info/help/base/multiuser.html), mine at the same time.
    static func compare(
        _ mine: MergeTime, _ theirs: MergeTime, changed: (mine: Bool, theirs: Bool)?, asking kind: MergeConflict.Kind
    ) -> Choice {
        if let changed {
            if changed.mine, !changed.theirs { return Choice(side: .mine) }
            if changed.theirs, !changed.mine, theirs > mine { return Choice(side: .theirs) }
        }
        return Choice(side: theirs > mine ? .theirs : .mine, conflict: kind)
    }

    private func content(_ mine: MergeTree.Node, _ theirs: MergeTree.Node, base: MergeTree.Node?) -> Choice {
        if mine.content == theirs.content {
            return Choice(side: theirs.modified > mine.modified ? .theirs : .mine, differs: false)
        }
        if let first = mine.entry, let second = theirs.entry {
            let fromTheirs = comes(first, digester: self.mine.digester, from: theirs)
            let fromMine = comes(second, digester: self.theirs.digester, from: mine)
            if fromTheirs != fromMine { return Choice(side: fromTheirs ? .mine : .theirs) }
        }
        return Self.compare(mine.modified, theirs.modified, changed: base.map { base in
            (mine.content != base.content, theirs.content != base.content)
        }, asking: .edited)
    }

    /// Whether the entry's history holds that version: the entry was then edited from it, whatever the clocks say. The same
    /// content at an earlier time is an older state, that the version may have gone back to since.
    private func comes(_ entry: Entry, digester: MergeDigester, from version: MergeTree.Node) -> Bool {
        entry.history.contains { item in
            MergeTime(item.times?.lastModification) >= version.modified && digester.content(of: item) == version.content
        }
    }

    private func place(_ mine: MergeTree.Node, _ theirs: MergeTree.Node, base: MergeTree.Node?) -> Choice {
        let latest: MergeSide = theirs.located > mine.located ? .theirs : .mine
        guard let first = mine.parent, let second = theirs.parent, first != second else { return Choice(side: latest, differs: false) }
        // Each side's bin: deleted on both.
        if first == self.mine.bin, second == self.theirs.bin { return Choice(side: latest) }
        // `PreviousParentGroup` says that this move was made from the other version's place.
        let fromTheirs = mine.previousParent == second.uuid && mine.located > theirs.located
        let fromMine = theirs.previousParent == first.uuid && theirs.located > mine.located
        if fromTheirs != fromMine { return Choice(side: fromTheirs ? .mine : .theirs) }
        return Self.compare(mine.located, theirs.located, changed: base.map { base in
            (first != base.parent, second != base.parent)
        }, asking: .moved)
    }

    /// XSD `TDeletedObjects`: "this information can be used to decide whether an object has been deleted". An object absent
    /// without a row is kept. KeePass compares the deletion with the last modification only, and so loses an edit or a move
    /// made before a deletion on another device (KDBX-NOTES G36).
    private func deletion(of key: MergeKey) -> Deletion? {
        guard let side = onlySide(of: key), let node = tree(side).nodes[key],
              let deleted = tree(side.other).deletion(of: key) else { return nil }
        if let before = base?.nodes[key] {
            let untouched = before.content == node.content && before.parent == node.parent
            if untouched, side == .theirs || deleted >= node.modified { return .clean }
        } else if let known = base?.deletion(of: key) {
            // Deleted before the base already, and brought back since; or, on their side and not later than that deletion,
            // an older copy of the file.
            return side == .mine || node.modified > known ? nil : .conflict
        }
        return tree(side).binned.contains(key) ? .binned : .conflict
    }

    /// An object one side put in the bin while the other side edited it, or something in it, would be out of sight with that
    /// edit: a question, and out of the bin is suggested.
    private mutating func askBeforeRecycling() {
        for side in MergeSide.allCases where tree(side).bin != nil {
            let here = tree(side), there = tree(side.other)
            let edited = editedPlaces(on: side.other)
            for key in order {
                guard let place = places[key], place.differs, place.side == side || place.conflict != nil,
                      here.binned.contains(key), !there.binned.contains(key), edited.contains(key) else { continue }
                places[key] = Choice(side: side.other, conflict: .recycledBy(side))
            }
        }
    }

    /// The objects this side edited, added or moved, that the merge shows or asks about, and the groups that hold them.
    private func editedPlaces(on side: MergeSide) -> Set<MergeKey> {
        let nodes = tree(side).nodes
        var marked = Set<MergeKey>()
        for key in tree(side).order {
            guard let node = nodes[key] else { continue }
            let own: Bool
            var next: MergeKey?
            if let content = contents[key], let place = places[key] {
                own = content.differs && (content.side == side || content.conflict != nil)
                next = own ? key : place.differs && (place.side == side || place.conflict != nil) ? node.parent : nil
            } else {
                switch deletions[key] {
                case .clean, .binned: own = false
                case .conflict: own = true
                case nil: own = base?.nodes[key] == nil
                }
                next = own ? key : nil
            }
            while let current = next, marked.insert(current).inserted { next = nodes[current]?.parent }
        }
        return marked
    }

    // MARK: Conflicts

    /// Every conflict, settings first, then in document order. `suggested`: the resolution without a choice.
    func conflicts(in suggested: MergeResolution) -> [MergeConflict] {
        var conflicts = settings.compactMap(\.question)
        for key in order {
            func add(_ aspect: MergeAspect, _ kind: MergeConflict.Kind, _ side: MergeSide) {
                conflicts.append(MergeConflict(id: .init(subject: key.subject, aspect: aspect), kind: kind, suggested: side))
            }
            if let content = contents[key], let kind = content.conflict { add(.content, kind, content.side) }
            if let side = suggested.undone[key] {
                add(.place, .nested, side)
            } else if let place = places[key], let kind = place.conflict {
                add(.place, kind, place.side)
            }
            if deletions[key] == .conflict, let side = onlySide(of: key) { add(.deletion, .deletedBy(side.other), side) }
        }
        return conflicts
    }
}
