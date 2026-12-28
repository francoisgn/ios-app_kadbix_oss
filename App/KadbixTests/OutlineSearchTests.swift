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

    @Test("A recycle bin inside a subgroup is never searched either; only the bin Meta names is put apart")
    func nestedRecycleBin() throws {
        let kept = Self.group("Kept", [Self.entry("alpha kept")], searching: .enabled)
        let bin = Self.group("Bin", [Self.entry("alpha binned")], [kept], searching: .enabled)
        let other = Self.group("Old", [Self.entry("alpha old")])
        let root = Self.group("Root", [], [Self.group("Mail", [Self.entry("alpha mail")], [bin, other])])
        let outline = DatabaseOutline(root, recycleBin: bin.uuid)
        #expect(outline.search(EntrySearch("alpha")).map(\.row.title) == ["alpha mail", "alpha old"])
        #expect(outline.groups.first?.recycleBin?.id == bin.uuid)
        // Not even folded, whatever the settings of the bin and of a group in it.
        let binned = try #require(outline.groups.first?.recycleBin)
        #expect((binned.entries + binned.groups.flatMap(\.entries)).map { $0.searchText == nil } == [true, true])
    }

    @Test("A result keeps its identity from one keystroke to the next; a repeated entry UUID still gives distinct ids")
    func stableIdentity() {
        let outline = Self.outline().0
        let wide = outline.search(EntrySearch("alpha"))
        let narrow = outline.search(EntrySearch("alpha mail"))
        #expect(narrow.count == 1)
        #expect(narrow.first?.id == wide.first { $0.row.title == "Alpha mail" }?.id)

        let twin = Self.entry("alpha twin")
        var copy = Self.entry("alpha twin")
        copy.uuid = twin.uuid
        let results = DatabaseOutline(Self.group("Root", [twin, copy])).search(EntrySearch("twin"))
        #expect(Set(results.map(\.id)).count == 2)
        #expect(results.map(\.id.entry) == [twin.uuid, twin.uuid])
    }

    @Test("The recycle bin is an ordinary group once it is turned off: searched, unless its own setting says no")
    func binTurnedOff() {
        let bin = Self.group("Bin", [Self.entry("alpha bin")])
        let quiet = Self.group("Quiet", [Self.entry("alpha quiet")], searching: .disabled)
        // `recycleBinID` gives no bin when `RecycleBinEnabled` is false.
        let off = DatabaseOutline.recycleBinID(enabled: false, uuid: bin.uuid)
        let results = DatabaseOutline(Self.group("Root", [], [bin, quiet]), recycleBin: off).search(EntrySearch("alpha"))
        #expect(results.map(\.path) == [["Bin"]])
        #expect(results.map(\.groups) == [[bin.uuid]])
    }

    @Test("A query made only of combining marks lists nothing (#164)", arguments: ["\u{301}", "\u{64E}", "\u{FE0F}"])
    func marksOnly(query: String) {
        #expect(Self.outline().0.search(EntrySearch(query)).isEmpty)
    }

    @Test("An empty query gives no result")
    func empty() {
        #expect(Self.outline().0.search(EntrySearch("  ")).isEmpty)
    }
}
