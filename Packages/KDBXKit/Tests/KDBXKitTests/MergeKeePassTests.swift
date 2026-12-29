// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit
import Testing

/// LOT-016: the same pairs of files merged by Kadbix and by KeePass 2.62 (`Fixtures/keepass-2.62-merge`, black box). The
/// result is the same, or the difference is listed here with its reason (docs/lots/LOT-016-merge-engine.md).
@Suite("Merge: compared with KeePass 2.62")
struct MergeKeePassTests {
    typealias Fixture = MergeFixture

    struct Case: Sendable, CustomTestStringConvertible {
        let name: String
        /// Why the result is not KeePass's; nil when it is.
        var difference: String?
        var mine: @Sendable (inout Database) throws -> Void = { _ in }
        var theirs: @Sendable (inout Database) throws -> Void = { _ in }

        var testDescription: String { name }

        func run() throws -> MergeRun { try MergeRun(mine: mine, theirs: theirs) }
    }

    static let cases: [Case] = edits + deletions + places

    private static let edits: [Case] = [
        Case(name: "edited-here", mine: { try $0.retitle(11, "a", at: 5) }),
        Case(name: "edited-there", theirs: { try $0.retitle(11, "b", at: 5) }),
        Case(name: "edited-both-mine-later", mine: { try $0.retitle(11, "a", at: 5) }, theirs: { try $0.retitle(11, "b", at: 3) }),
        Case(name: "edited-both-theirs-later", mine: { try $0.retitle(11, "a", at: 3) }, theirs: { try $0.retitle(11, "b", at: 5) }),
        Case(name: "edited-both-same-time", difference: "KeePass takes theirs and this version is lost",
             mine: { try $0.retitle(11, "a", at: 5) }, theirs: { try $0.retitle(11, "b", at: 5) }),
        Case(name: "histories", mine: { try $0.retitle(11, "a1", at: 1); try $0.retitle(11, "a4", at: 4) },
             theirs: { try $0.retitle(11, "b2", at: 2); try $0.retitle(11, "b3", at: 3) }),
        Case(name: "histories-same-time", difference: "KeePass keeps one version per time",
             mine: { try $0.retitle(11, "a1", at: 1); try $0.retitle(11, "a4", at: 4) },
             theirs: { try $0.retitle(11, "b1", at: 1); try $0.retitle(11, "b3", at: 3) }),
        Case(name: "histories-limited", difference: "the version that lost the conflict is over the limit",
             mine: { $0.meta.historyMaxItems = 2; for hour in [2, 3, 4] { try $0.retitle(11, "a\(hour)", at: hour) } },
             theirs: { $0.meta.historyMaxItems = 2; try $0.retitle(11, "b1", at: 1) }),
        Case(name: "group-renamed-both", mine: { try $0.rename(1, "Ga", at: 5) }, theirs: { try $0.rename(1, "Gb", at: 3) }),
        Case(name: "root-renamed", theirs: { try $0.rename(0, "R", at: 5) }),
        Case(name: "added-both", mine: { try $0.add(Fixture.entry(20, "a", at: 3), to: Fixture.id(1), now: Fixture.at(3)) },
             theirs: { try $0.add(Fixture.group(21, "b", at: 4), to: Fixture.id(2), now: Fixture.at(4)) })
    ]

    private static let deletions: [Case] = [
        Case(name: "deleted-there", theirs: { try $0.erase(entry: 11, at: 7) }),
        Case(name: "deleted-both", mine: { try $0.erase(entry: 11, at: 5) }, theirs: { try $0.erase(entry: 11, at: 7) }),
        Case(name: "deleted-without-row", theirs: { $0.root.groups[0].entries.removeFirst() }),
        Case(name: "edited-after-deletion", mine: { try $0.retitle(11, "a", at: 9) }, theirs: { try $0.erase(entry: 11, at: 7) }),
        Case(name: "edited-before-deletion", difference: "KeePass deletes the entry and its edit",
             mine: { try $0.retitle(11, "a", at: 5) }, theirs: { try $0.erase(entry: 11, at: 7) }),
        Case(name: "moved-and-deleted", difference: "KeePass deletes what was moved, even later",
             mine: { try $0.moveEntry(11, to: 2, at: 9) }, theirs: { try $0.erase(entry: 11, at: 7) }),
        Case(name: "group-deleted", theirs: { try $0.erase(group: 3, at: 7) }),
        Case(name: "group-deleted-entry-edited-after", mine: { try $0.retitle(13, "D2", at: 9) },
             theirs: { try $0.erase(group: 3, at: 7) }),
        Case(name: "group-deleted-entry-edited-before", difference: "KeePass deletes the entry and its edit",
             mine: { try $0.retitle(13, "D2", at: 5) }, theirs: { try $0.erase(group: 3, at: 7) }),
        Case(name: "group-deleted-entry-added", mine: { try $0.add(Fixture.entry(20, "N", at: 3), to: Fixture.id(3), now: Fixture.at(3)) },
             theirs: { try $0.erase(group: 3, at: 7) }),
        Case(name: "group-deleted-entry-moved-in", mine: { try $0.moveEntry(12, to: 3, at: 3) },
             theirs: { try $0.erase(group: 3, at: 7) }),
        Case(name: "group-renamed-and-deleted", difference: "KeePass deletes the group and its new name",
             mine: { try $0.rename(3, "S2", at: 5) }, theirs: { try $0.erase(group: 3, at: 7) })
    ]

    private static let places: [Case] = [
        Case(name: "moved-here-edited-there", mine: { try $0.moveEntry(11, to: 2, at: 3) }, theirs: { try $0.retitle(11, "b", at: 5) }),
        Case(name: "moved-both", mine: { try $0.moveEntry(11, to: 2, at: 3) }, theirs: { try $0.moveEntry(11, to: 3, at: 5) }),
        Case(name: "moved-both-same-time", difference: "same place; the kept move is dated by the merge, for a third device",
             mine: { try $0.moveEntry(11, to: 2, at: 5) }, theirs: { try $0.moveEntry(11, to: 3, at: 5) }),
        Case(name: "moved-into-each-other", difference: "same tree; the undone move is dated by the merge, for a third device",
             mine: { try $0.moveGroup(1, to: 2, at: 5) }, theirs: { try $0.moveGroup(2, to: 1, at: 3) }),
        Case(name: "moved-into-each-other-theirs-later", difference: "KeePass keeps the earlier move, of the open vault",
             mine: { try $0.moveGroup(1, to: 2, at: 3) }, theirs: { try $0.moveGroup(2, to: 1, at: 5) }),
        Case(name: "bin-both", difference: "KeePass leaves the other bin as a group, with what was deleted in it",
             mine: { $0.makeBin(30, at: 5); try $0.moveEntry(11, to: 30, at: 5) },
             theirs: { $0.makeBin(31, at: 3); try $0.moveEntry(12, to: 31, at: 3) }),
        Case(name: "edited-and-binned", difference: "KeePass puts the entry in the bin with its edit",
             mine: { $0.makeBin(30, at: 0); try $0.retitle(11, "a", at: 3) },
             theirs: { $0.makeBin(30, at: 0); try $0.moveEntry(11, to: 30, at: 5) })
    ]

    static func expected() throws -> [String: String] {
        try JSONDecoder().decode([String: String].self, from: Data(fixture("expected", "json").utf8))
    }

    private static func fixture(_ name: String, _ type: String) throws -> String {
        let folder = "Fixtures/keepass-2.62-merge"
        let url = try #require(Bundle.module.url(forResource: name, withExtension: type, subdirectory: folder))
        return try String(contentsOf: url, encoding: .utf8)
    }

    /// The order in a group is left out: KeePass places by `LocationChanged`, Kadbix as each side had it.
    static func text(_ database: Database) -> String {
        var sorted = database
        for path in [[], [0], [0, 0], [0, 1], [1], [1, 0], [2], [2, 0]] where path.indices.allSatisfy({ depth in
            sorted.group(at: path.prefix(depth)).groups.indices.contains(path[depth])
        }) {
            Database.modify(&sorted.root, path: path[...]) { group in
                group.entries.sort { $0.uuid.uuidString < $1.uuid.uuidString }
                group.groups.sort { $0.uuid.uuidString < $1.uuid.uuidString }
            }
        }
        return Fixture.text(sorted)
    }

    @Test("The same result as KeePass 2.62, or a listed difference", arguments: cases)
    func sameAsKeePass(item: Case) throws {
        let keePass = try #require(Self.expected()[item.name])
        let ours = Self.text(try item.run().database())
        if item.difference == nil {
            #expect(ours == keePass)
        } else {
            #expect(ours != keePass, "a listed difference that is none any more")
        }
    }

    // MARK: Live, `merge.sh`

    static let folder = ProcessInfo.processInfo.environment["KADBIX_MERGE_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
    /// The throwaway password of the KeePass fixtures (MANIFEST.md), kept with them.
    static func key() throws -> CompositeKey { try CompositeKey(password: fixture("password", "txt"), keyFile: nil) }

    @Test("Writes the pairs KeePass merges", .enabled(if: folder != nil))
    func writePairs() throws {
        let folder = try #require(Self.folder)
        for item in Self.cases {
            let run = try item.run()
            for (name, side) in [("mine", run.mine), ("theirs", run.theirs)] {
                var database = side
                database.saveSettings = try KDBXSaveTests.settings()
                let data = try KDBXDatabase.save(database, key: Self.key(), options: .tests())
                try data.write(to: folder.appendingPathComponent("\(item.name).\(name).kdbx"))
            }
        }
    }

    @Test("Reads KeePass's results into expected.json", .enabled(if: folder != nil))
    func readResults() throws {
        let folder = try #require(Self.folder)
        var results: [String: String] = [:]
        for item in Self.cases {
            let data = try Data(contentsOf: folder.appendingPathComponent(item.name + ".keepass.kdbx"))
            results[item.name] = Self.text(try KDBXDatabase.open(data, key: Self.key(), options: .tests()))
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
        try encoder.encode(results).write(to: folder.appendingPathComponent("expected.json"))
    }
}
