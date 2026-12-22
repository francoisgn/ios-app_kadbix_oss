// SPDX-License-Identifier: MPL-2.0
import Foundation

// The source tree of an import (#240) and the user's selection in it (#159): rules in DatabaseImport.swift, gaps in
// KDBX-NOTES G29. Walks are iterative (see `Database.modify`).

/// The source as the import sees it: its groups in document order (pre-order), each with the entries to import,
/// the recycle bin's subtree left out; then transformed and assembled into groups.
struct ImportSourceTree {
    struct Node {
        /// The group's own fields; `entries` and `groups` empty.
        var group: Group
        var entries: [Entry]
        let parent: Int?
    }

    var nodes: [Node] = []
    /// Every source entry to import, in document order, with its node.
    var entries: [(entry: Entry, node: Int)] {
        get { nodes.indices.flatMap { node in nodes[node].entries.map { (entry: $0, node: node) } } }
        set {
            for node in nodes.indices { nodes[node].entries = [] }
            for item in newValue { nodes[item.node].entries.append(item.entry) }
        }
    }
    /// The entries of the source's recycle bin, at any depth: not imported.
    var binEntries: [UUID] = []
    /// Every source entry outside the recycle bin, in document order, before the `only` and `selection` filters.
    var sourceEntries: [Entry] = []
    /// The UUIDs of `selection` found as a group or an entry outside the recycle bin.
    private var selected = Set<UUID>()
    /// Those of `selected` found more than once there: a repeated UUID (G4), or one a group and an entry share (G27).
    private var ambiguous = Set<UUID>()
    /// Nodes that hold, or have below them, an entry to import, and without `only` the groups a selection chose with
    /// their subtrees; all of them without a filter.
    private var kept: [Bool] = []

    init(_ source: Database, only: Set<UUID>?, selection: Set<UUID>? = nil) {
        let bin = source.binUUID(TreeIndex(source.root))
        var pending = [Pending(group: source.root, parent: nil, inChosen: false)]
        var chosenNodes: [Bool] = []
        while let next = pending.popLast() {
            let (group, parent, inChosen) = (next.group, next.parent, next.inChosen)
            if parent != nil, group.uuid == bin {
                Database.forEachGroup(group) { binEntries += $0.entries.map(\.uuid) }
                continue
            }
            let chosen = inChosen || selection?.contains(group.uuid) == true
            if selection?.contains(group.uuid) == true { found(group.uuid) }
            var own = group
            own.entries = []
            own.groups = []
            sourceEntries += group.entries
            var entries = group.entries
            if let selection {
                for entry in entries where selection.contains(entry.uuid) { found(entry.uuid) }
                if !chosen { entries = entries.filter { selection.contains($0.uuid) } }
            }
            if let only { entries = entries.filter { only.contains($0.uuid) } }
            nodes.append(Node(group: own, entries: entries, parent: parent))
            chosenNodes.append(chosen && only == nil)
            pending += group.groups.reversed().map { Pending(group: $0, parent: nodes.count - 1, inChosen: chosen) }
        }
        kept = nodes.map { _ in only == nil && selection == nil }
        if only != nil || selection != nil {
            for node in nodes.indices.reversed() where kept[node] || chosenNodes[node] || !nodes[node].entries.isEmpty {
                kept[node] = true
                if let parent = nodes[node].parent { kept[parent] = true }
            }
        }
    }

    /// A group still to walk: its parent node, and whether a selected group holds it.
    private struct Pending {
        let group: Group
        let parent: Int?
        let inChosen: Bool
    }

    /// Records an object the selection names.
    private mutating func found(_ uuid: UUID) {
        if !selected.insert(uuid).inserted { ambiguous.insert(uuid) }
    }

    /// Refuses an empty selection, or one with a UUID that names no object, or several, outside the source's recycle bin.
    func check(_ selection: Set<UUID>?) throws(DatabaseImportError) {
        guard let selection else { return }
        guard !selection.isEmpty else { throw .emptySelection }
        let unknown = selection.subtracting(selected)
        guard unknown.isEmpty else { throw .unknownSelection(unknown.sorted { $0.uuidString < $1.uuidString }) }
        guard ambiguous.isEmpty else { throw .ambiguousSelection(ambiguous.sorted { $0.uuidString < $1.uuidString }) }
    }

    /// The nodes to import, in document order; the others hold no entry.
    var keptNodes: [Int] { nodes.indices.filter { kept[$0] } }

    /// The kept child nodes of a node, in document order.
    func children(of node: Int) -> [Int] {
        // Children follow their parent in pre-order; a linear scan per call is enough for the few calls per node.
        nodes.indices.filter { nodes[$0].parent == node && kept[$0] }
    }

    /// The node as a group holding its kept subtree, built bottom-up without recursion.
    func assembled(_ top: Int) -> Group {
        var built: [Int: Group] = [:]
        var order: [Int] = []
        var pending = [top]
        while let node = pending.popLast() {
            order.append(node)
            pending += children(of: node)
        }
        for node in order.reversed() {
            var group = nodes[node].group
            group.entries = nodes[node].entries
            group.groups = children(of: node).compactMap { built.removeValue(forKey: $0) }
            built[node] = group
        }
        return built[top] ?? nodes[top].group
    }
}
