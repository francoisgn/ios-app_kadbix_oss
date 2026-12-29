// SPDX-License-Identifier: MPL-2.0
import Foundation

extension MergeEngine {
    /// The merged history of an entry both versions have, when it is not the taken version's own.
    struct History {
        var items: [HistoryItem]
        /// Whether it has versions the open vault, or the file, did not have in its history.
        var isNew: (mine: Bool, theirs: Bool)
    }

    /// A history item as its version has it. Made part of the merged vault (`MergePool.adopting`) only there: made for the plan
    /// too, it would be freed with it, one stack frame per level of a history as deep as the file allows.
    struct HistoryItem {
        let entry: Entry
        let side: MergeSide
        /// The same version elsewhere, whose unknown XML it takes in.
        var copies: [Entry] = []
    }

    private struct Item {
        let version: MergeVersion
        let entry: Entry
        let side: MergeSide
    }

    /// "History entries are merged, without performing deletions", then the vault's own limits, the version not kept "stored
    /// as a history entry" (https://keepass.info/help/v2/sync.html): sorted by time, each version once. Two different versions
    /// of the same second are both kept, and the limits never remove the version that lost a conflict (KDBX-NOTES G37).
    func history(of key: MergeKey, taken: Choice, limits: Meta) -> History? {
        guard let mineNode = mine.nodes[key], let mineEntry = mineNode.entry,
              let theirsNode = theirs.nodes[key], let theirsEntry = theirsNode.entry else { return nil }
        guard taken.differs || !mineEntry.history.isEmpty || !theirsEntry.history.isEmpty else { return nil }
        let versions = (mine: mineEntry.history.map(mine.digester.version(ofItem:)),
                        theirs: theirsEntry.history.map(theirs.digester.version(ofItem:)))
        let known = (mine: Set(versions.mine), theirs: Set(versions.theirs))
        // Mine first: of two copies of one version, the one no other app has saved is the richer (white space). It takes in the
        // unknown XML of the others.
        var items: [Item] = []
        // The version not kept: beside the limits when it lost a conflict. Theirs, already in mine's history, stays within
        // them: without a base, the next merge sees there which version comes from the other. Mine needs no such trace, and
        // keeping it would make that merge choose other versions: both sides are then the same.
        var kept: MergeVersion?
        let isReplaced = taken.differs || (mineNode.modified != theirsNode.modified && !Self.holds(taken.side == .mine
            ? (theirsEntry, mineEntry) : (mineEntry, theirsEntry)))
        for (side, node, entry, versions) in [
            (MergeSide.mine, mineNode, mineEntry, versions.mine), (.theirs, theirsNode, theirsEntry, versions.theirs)
        ] {
            items += zip(versions, entry.history).map { Item(version: $0, entry: $1, side: side) }
            guard isReplaced, side != taken.side else { continue }
            var replaced = entry
            replaced.history = []
            let version = MergeVersion(time: node.modified, content: node.content)
            kept = version
            items.append(Item(version: version, entry: replaced, side: side))
        }
        let isTrace = taken.side == .mine && kept.map(known.mine.contains) == true
        if taken.conflict == nil, !isTrace { kept = nil }
        let copies = Dictionary(grouping: items, by: \.version)
        let sorted = copies.values.compactMap(\.first).sorted {
            $0.version.time == $1.version.time
                ? $0.version.content.lexicographicallyPrecedes($1.version.content) : $0.version.time < $1.version.time
        }
        let entries = sorted.map { item in
            HistoryItem(entry: item.entry, side: item.side, copies: copies[item.version, default: []].dropFirst().map(\.entry))
        }
        let sized = sorted.map { item in
            var entry = item.entry
            entry.history = []
            return pool.adopting(entry, from: item.side)
        }
        let left = Database.withinLimits(
            sized, maxItems: limits.historyMaxItems, maxSize: limits.historyMaxSize, pool: pool.binaries,
            keeping: kept.flatMap { kept in sorted.firstIndex { $0.version == kept } }, isCounted: taken.conflict == nil)
        guard left.allSatisfy({ known.mine.contains(sorted[$0].version) }) else {
            let isNewForTheirs = !left.allSatisfy { known.theirs.contains(sorted[$0].version) }
            return History(items: left.map { entries[$0] }, isNew: (true, isNewForTheirs))
        }
        // Nothing new for mine: it stays as it is, order and limits included, so that merging again changes nothing.
        var merged = Dictionary(uniqueKeysWithValues: zip(sorted.map(\.version), entries))
        let own = zip(versions.mine, mineEntry.history).map { version, item in
            merged.removeValue(forKey: version) ?? HistoryItem(entry: item, side: .mine)
        }
        return History(items: own, isNew: (false, !known.mine.isSubset(of: known.theirs)))
    }

    /// Whether the later of two entries with the same content (`MergeDigester`) has every value of the earlier, byte for byte.
    private static func holds(_ pair: (earlier: Entry, later: Entry)) -> Bool {
        let later = Dictionary(grouping: pair.later.fields, by: \.key)
        return pair.earlier.fields.allSatisfy { field in
            later[field.key]?.contains { $0.value.hasSameBytes(as: field.value) } ?? field.value.bytes.isEmpty
        }
    }
}
