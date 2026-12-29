// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit

/// Small vaults for the merge tests (LOT-016), with fixed UUIDs and times in hours, and a text form to compare them.
///
///     Root(0) ─┬─ G(1) ─┬─ entries E(11), F(12)
///              │        └─ S(3) ── entry D(13)
///              └─ H(2)
enum MergeFixture {
    static func id(_ number: Int) -> UUID {
        UUID(uuid: (0xAA, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, UInt8(number >> 8 & 0xFF), UInt8(number & 0xFF)))
    }

    /// 2026-01-01 00:00 UTC plus `hours`.
    static func at(_ hours: Int) -> KDBXTimestamp { KDBXTimestamp(secondsSinceYearOne: 63_902_822_400 + Int64(hours) * 3_600) }

    /// When the tests merge.
    static let now = at(100)

    static func times(_ hours: Int) -> Times {
        Times(creation: at(hours), lastModification: at(hours), lastAccess: at(hours), usageCount: 0, locationChanged: at(hours))
    }

    static func entry(_ number: Int, _ title: String, at hours: Int = 0) -> Entry {
        Entry(uuid: id(number), times: times(hours), fields: [EntryField(key: "Title", value: .plain(title))])
    }

    static func group(_ number: Int, _ name: String, at hours: Int = 0, entries: [Entry] = [], groups: [Group] = []) -> Group {
        Group(uuid: id(number), name: name, times: times(hours), entries: entries, groups: groups)
    }

    static func database(_ root: Group) -> Database {
        var meta = Meta()
        meta.historyMaxItems = 10
        meta.historyMaxSize = 6 << 20
        return Database(formatVersion: .init(major: 4, minor: 0), meta: meta, root: root, deletedObjects: [], binaries: [],
                        unknown: UnknownXML(), saveSettings: nil)
    }

    static func base() -> Database {
        let inner = group(3, "S", entries: [entry(13, "D")])
        let first = group(1, "G", entries: [entry(11, "E"), entry(12, "F")], groups: [inner])
        return database(group(0, "Root", groups: [first, group(2, "H")]))
    }

    /// Everything a merge decides, one object per line: title, times in hours, history, then the deleted objects.
    static func text(_ database: Database) -> String {
        var lines: [String] = []
        var pending = [(database.root, "")]
        while let (group, indent) = pending.popLast() {
            lines.append(indent + "[" + name(group.uuid) + " " + group.name + stamps(group.times) + "]")
            lines += group.entries.map { indent + "  " + text($0) }
            pending += group.groups.reversed().map { ($0, indent + "  ") }
        }
        let deleted = database.deletedObjects.map { name($0.uuid) + "@" + hours($0.deletionTime) }.sorted()
        return (lines + ["deleted: " + deleted.joined(separator: " ")]).joined(separator: "\n")
    }

    static func text(_ entry: Entry) -> String {
        let history = entry.history.map { title($0) + "@" + hours($0.times?.lastModification) }
        return name(entry.uuid) + " " + title(entry) + stamps(entry.times)
            + (history.isEmpty ? "" : " (" + history.joined(separator: ", ") + ")")
    }

    static func title(_ entry: Entry) -> String { entry.field("Title")?.value.text ?? "-" }

    static func title(_ database: Database, _ number: Int) -> String? { database.firstEntry(id(number)).map(title) }

    static func history(_ database: Database, _ number: Int) -> [String] {
        (database.firstEntry(id(number))?.history ?? []).map(title)
    }

    /// The number of the group that holds the entry or the group.
    static func parent(_ database: Database, _ number: Int) -> Int? {
        var found: Int?
        Database.forEachGroup(database.root) { group in
            guard group.entries.contains(where: { $0.uuid == id(number) }) || group.groups.contains(where: { $0.uuid == id(number) })
            else { return }
            found = Int(group.uuid.uuid.14) << 8 | Int(group.uuid.uuid.15)
        }
        return found
    }

    static func deleted(_ database: Database) -> [UUID: KDBXTimestamp?] {
        Dictionary(database.deletedObjects.map { ($0.uuid, $0.deletionTime) }, uniquingKeysWith: { first, _ in first })
    }

    private static func name(_ uuid: UUID) -> String {
        uuid.uuid.0 == 0xAA ? String(Int(uuid.uuid.14) << 8 | Int(uuid.uuid.15)) : "new"
    }

    static func hours(_ time: KDBXTimestamp?) -> String {
        guard let time else { return "-" }
        let seconds = time.secondsSinceYearOne - at(0).secondsSinceYearOne
        return String(seconds / 3_600) + (seconds % 3_600 == 0 ? "" : "+")
    }

    private static func stamps(_ times: Times?) -> String {
        " m" + hours(times?.lastModification) + " l" + hours(times?.locationChanged)
    }
}

/// Edits at a given hour, by fixture number.
extension Database {
    mutating func retitle(_ number: Int, _ title: String, at hours: Int) throws {
        guard var entry = firstEntry(MergeFixture.id(number)) else { throw DatabaseEditError.unknownEntry(MergeFixture.id(number)) }
        entry.fields = [EntryField(key: "Title", value: .plain(title))]
        try update(entry, now: MergeFixture.at(hours))
    }

    mutating func rename(_ number: Int, _ name: String, at hours: Int) throws {
        guard var group = group(MergeFixture.id(number)) else { throw DatabaseEditError.unknownGroup(MergeFixture.id(number)) }
        group.name = name
        try update(group, now: MergeFixture.at(hours))
    }

    mutating func moveEntry(_ number: Int, to group: Int, at hours: Int) throws {
        try moveEntry(MergeFixture.id(number), to: MergeFixture.id(group), now: MergeFixture.at(hours))
    }

    mutating func moveGroup(_ number: Int, to group: Int, at hours: Int) throws {
        try moveGroup(MergeFixture.id(number), to: MergeFixture.id(group), now: MergeFixture.at(hours))
    }

    /// For good, whatever the recycle bin.
    mutating func erase(entry number: Int, at hours: Int) throws {
        try withoutBin { try $0.deleteEntry(MergeFixture.id(number), recycleBinName: "", now: MergeFixture.at(hours)) }
    }

    /// For good, with what it holds.
    mutating func erase(group number: Int, at hours: Int) throws {
        try withoutBin { try $0.deleteGroup(MergeFixture.id(number), recycleBinName: "", now: MergeFixture.at(hours)) }
    }

    /// Creates the recycle bin `number`.
    mutating func makeBin(_ number: Int, at hours: Int) {
        root.groups.append(MergeFixture.group(number, "Bin", at: hours))
        meta.recycleBinUUID = MergeFixture.id(number)
        meta.recycleBinChanged = MergeFixture.at(hours)
    }

    private mutating func withoutBin(_ body: (inout Database) throws -> Void) rethrows {
        let enabled = meta.recycleBinEnabled
        meta.recycleBinEnabled = false
        defer { meta.recycleBinEnabled = enabled }
        try body(&self)
    }
}

/// One merge of two edited copies of a base vault.
struct MergeRun {
    typealias Edit = (inout Database) throws -> Void

    let base: Database, mine: Database, theirs: Database
    let plan: MergePlan

    init(from start: Database = MergeFixture.base(), knowsBase: Bool = true, mine: Edit = { _ in }, theirs: Edit = { _ in }) throws {
        base = start
        var first = start, second = start
        try mine(&first)
        try theirs(&second)
        self.mine = first
        self.theirs = second
        plan = try first.mergePlan(with: second, base: knowsBase ? start : nil)
    }

    var kinds: [MergeConflict.Kind] { plan.conflicts.map(\.kind) }

    /// The merge with the suggested sides, or with `side` for every conflict.
    func merged(_ side: MergeSide? = nil) throws -> MergeResult {
        let choices = side.map { side in Dictionary(uniqueKeysWithValues: plan.conflicts.map { ($0.id, side) }) }
        return try plan.merged(choices: choices ?? [:], recycleBinName: "Bin", now: MergeFixture.now)
    }

    func database(_ side: MergeSide? = nil) throws -> Database { try merged(side).database }
}
