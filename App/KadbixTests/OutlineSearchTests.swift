// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit
import Testing
@testable import Kadbix

/// Search in an open vault (LOT-024 part 1): results in document order with their group path; the recycle bin and
/// groups whose searching is disabled (inherited) are left out.
@Suite("Outline search")
struct OutlineSearchTests {
    static func entry(_ title: String, notes: String = "") -> Entry {
        Entry(uuid: UUID(), fields: [EntryField(key: "Title", value: .plain(title)), EntryField(key: "Notes", value: .plain(notes))])
    }

    static func group(_ name: String, _ entries: [Entry], _ groups: [Group] = [], searching: InheritableSetting? = nil) -> Group {
        var group = Group(uuid: UUID(), name: name)
        group.entries = entries
        group.groups = groups
        group.enableSearching = searching
        return group
    }

    /// Root ─ Mail (alpha) ─ Work (alpha work) ; Hidden [searching off] ─ Inside [inherits] (alpha hidden) ; Bin (alpha bin)
    static func outline() -> (DatabaseOutline, binID: UUID) {
        let bin = group("Recycle Bin", [entry("alpha bin")])
        let root = group("Root", [entry("alpha root")], [
            group("Mail", [entry("Alpha mail")], [group("Work", [entry("beta", notes: "alpha work")])]),
            group("Hidden", [entry("alpha hidden")], [group("Inside", [entry("alpha inside")])], searching: .disabled),
            group("Again", [], [group("On", [entry("alpha on")], searching: .enabled)], searching: .disabled),
            bin
        ])
        return (DatabaseOutline(root, recycleBin: bin.uuid), bin.uuid)
    }

    @Test("Results in document order, each with its group path below the root")
    func results() {
        let results = Self.outline().0.search(EntrySearch("alpha"))
        #expect(results.map(\.row.title) == ["alpha root", "Alpha mail", "beta", "alpha on"])
        #expect(results.map(\.path) == [[], ["Mail"], ["Mail", "Work"], ["Again", "On"]])
    }

    @Test("Searching disabled on a group leaves out it and the subgroups that inherit; a subgroup can turn it back on")
    func enableSearching() {
        let titles = Self.outline().0.search(EntrySearch("alpha")).map(\.row.title)
        #expect(!titles.contains("alpha hidden"))
        #expect(!titles.contains("alpha inside"))
        #expect(titles.contains("alpha on"))
    }

    @Test("The recycle bin is never searched")
    func recycleBin() {
        #expect(!Self.outline().0.search(EntrySearch("alpha")).map(\.row.title).contains("alpha bin"))
    }

    @Test("An empty query gives no result")
    func empty() {
        #expect(Self.outline().0.search(EntrySearch("  ")).isEmpty)
    }
}
