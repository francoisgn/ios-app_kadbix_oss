// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit
import Testing

/// SplitMix64 (public domain algorithm, Steele, Lea and Flood, OOPSLA 2014): a run is named by its seed.
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64
    init(_ seed: Int) { state = UInt64(seed) }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }
}

/// LOT-016: what holds for any two versions of a vault, on random trees and edits, and on hostile ones.
@Suite("Merge: properties")
struct MergePropertyTests {
    typealias Fixture = MergeFixture
    /// The last ones found a second merge that changed a history under the limits (review of #377).
    static let seeds = Array(0..<400) + [631, 1_145, 1_192, 1_222]

    /// Random edits through the public API, at random hours (clocks do not agree) or at `clock` and after, every other hour.
    /// Titles are unique (`tag`), so that a
    /// version can be looked for.
    static func edit( // swiftlint:disable:this cyclomatic_complexity
        _ database: inout Database, tag: String, count: Int, clock: Int? = nil, using random: inout SeededGenerator
    ) {
        for step in 0..<count {
            let now = Fixture.at(clock.map { $0 + 2 * step } ?? Int.random(in: 0..<30, using: &random))
            var groups: [Group] = [], entries: [Entry] = []
            Database.forEachGroup(database.root) { groups.append($0); entries += $0.entries }
            let group = groups.randomElement(using: &random) ?? database.root, target = groups.randomElement(using: &random) ?? group
            let entry = entries.randomElement(using: &random)
            let title = "\(tag)\(step)"
            // An edit the engine refuses (the root, into itself) does nothing.
            switch Int.random(in: 0..<10, using: &random) {
            case 0:
                let added = Entry(uuid: uuid(&random), fields: [EntryField(key: "Title", value: .plain(title))])
                _ = try? database.add(added, to: group.uuid, now: now)
            case 1: _ = try? database.add(Group(uuid: uuid(&random), name: title), to: group.uuid, now: now)
            case 2, 3, 4:
                guard var entry else { continue }
                entry.fields[0].value = .plain(title)
                if Bool.random(using: &random) {
                    entry.binaries = [EntryBinary(key: "f", ref: database.attachmentReference(Array(title.utf8), protectInMemory: false))]
                }
                _ = try? database.update(entry, now: now)
            case 5:
                var renamed = group
                renamed.name = title
                _ = try? database.update(renamed, now: now)
            case 6: if let entry { _ = try? database.moveEntry(entry.uuid, to: target.uuid, now: now) }
            case 7: _ = try? database.moveGroup(group.uuid, to: target.uuid, now: now)
            case 8: if let entry { _ = try? database.deleteEntry(entry.uuid, recycleBinName: "Bin", now: now) }
            default:
                if Bool.random(using: &random) {
                    _ = try? database.deleteGroup(group.uuid, recycleBinName: "Bin", now: now)
                } else {
                    database.emptyRecycleBin(now: now)
                }
            }
        }
    }

    static func uuid(_ random: inout SeededGenerator) -> UUID {
        var bytes = UUID().uuid
        withUnsafeMutableBytes(of: &bytes) { bytes in
            for offset in [0, 8] { bytes.storeBytes(of: random.next(), toByteOffset: offset, as: UInt64.self) }
        }
        return UUID(uuid: bytes)
    }

    static func run(_ seed: Int, knowsBase: Bool = true, clocksAgree: Bool = false) throws -> MergeRun {
        var random = SeededGenerator(seed)
        var start = Fixture.base()
        start.meta.historyMaxItems = [-1, -1, 0, 2].randomElement(using: &random)
        start.meta.recycleBinEnabled = Bool.random(using: &random)
        // Three in four have a bin; the others may each make one, whose UUID is new at each run.
        if !seed.isMultiple(of: 4) { start.makeBin(30, at: 0) }
        edit(&start, tag: "s", count: 12, clock: clocksAgree ? 1 : nil, using: &random)
        let frozen = random
        return try MergeRun(from: start, knowsBase: knowsBase, mine: { database in
            var random = frozen
            edit(&database, tag: "m", count: Int.random(in: 0..<9, using: &random), clock: clocksAgree ? 40 : nil, using: &random)
        }, theirs: { database in
            var random = SeededGenerator(seed &+ 1_000_003)
            edit(&database, tag: "t", count: Int.random(in: 0..<9, using: &random), clock: clocksAgree ? 41 : nil, using: &random)
        })
    }

    static func choices(_ plan: MergePlan, seed: Int) -> [MergeConflictID: MergeSide] {
        var random = SeededGenerator(seed)
        return plan.conflicts.reduce(into: [:]) { $0[$1.id] = Bool.random(using: &random) ? .mine : .theirs }
    }

    static func titles(_ entry: Entry) -> Set<String> { Set([Fixture.title(entry)] + entry.history.map(Fixture.title)) }

    static func everything(_ database: Database) -> String { ModelDump.text(database) + Fixture.text(database) }

    @Test("The same input gives the same output, and merging again changes nothing", arguments: [true, false])
    func deterministicAndStable(knowsBase: Bool) throws {
        for seed in Self.seeds {
            let run = try Self.run(seed, knowsBase: knowsBase)
            let choices = seed.isMultiple(of: 2) ? [:] : Self.choices(run.plan, seed: seed)
            let merged = try run.plan.merged(choices: choices, recycleBinName: "Bin", now: Fixture.now).database
            let again = try run.mine.mergePlan(with: run.theirs, base: knowsBase ? run.base : nil)
                .merged(choices: choices, recycleBinName: "Bin", now: Fixture.now).database
            // Another plan names a new bin otherwise; the same plan does not.
            let same = try run.plan.merged(choices: choices, recycleBinName: "Bin", now: Fixture.now).database
            #expect(Self.everything(merged) == Self.everything(same), "seed \(seed)")
            #expect(Fixture.text(merged) == Fixture.text(again), "seed \(seed)")
            // As documented: the base of the next merge is the version merged here. Then nothing is left to ask.
            let next = try merged.mergePlan(with: run.theirs, base: run.theirs)
            #expect(next.conflicts.isEmpty, "seed \(seed): \(next.conflicts)")
            #expect(next.changes.allSatisfy { $0.from == .mine }, "seed \(seed): \(next.changes)")
            // The older base asks again, and suggests the same.
            for base in choices.isEmpty ? [run.theirs, knowsBase ? run.base : nil] : [run.theirs] {
                let twice = try merged.mergePlan(with: run.theirs, base: base).merged(recycleBinName: "Bin", now: Fixture.at(200)).database
                #expect(Fixture.text(twice) == Fixture.text(merged), "seed \(seed)")
            }
        }
    }

    @Test("No version disappears: each entry's current version on either side is in the result, or its deletion was known")
    func nothingLost() throws {
        for seed in Self.seeds {
            let run = try Self.run(seed)
            for choices in [[:], Self.choices(run.plan, seed: seed)] {
                let result = try run.plan.merged(choices: choices, recycleBinName: "Bin", now: Fixture.now)
                let merged = result.database
                #expect(merged.repeatedUUIDs.isEmpty, "seed \(seed)")
                for (side, other) in [(run.mine, run.theirs), (run.theirs, run.mine)] {
                    var entries: [Entry] = []
                    Database.forEachGroup(side.root) { entries += $0.entries }
                    for entry in entries {
                        let title = Fixture.title(entry), before = run.base.firstEntry(entry.uuid).map(Fixture.title)
                        guard let kept = merged.firstEntry(entry.uuid) else {
                            #expect(other.firstEntry(entry.uuid) == nil && Fixture.deleted(merged)[entry.uuid] != nil, "seed \(seed)")
                            // Without a choice, only what nobody changed since the base goes.
                            #expect(!choices.isEmpty || title == before, "seed \(seed): \(title)")
                            continue
                        }
                        let limited = run.mine.meta.historyMaxItems != -1
                        #expect(Self.titles(kept).contains(title) || (limited && title == before), "seed \(seed): \(title)")
                    }
                }
                var deadRows = Set(merged.deletedObjects.map(\.uuid))
                deadRows.formIntersection(merged.liveUUIDs)
                #expect(deadRows.isEmpty, "seed \(seed)")
            }
        }
    }

    @Test("With clocks that agree, a merge without a question gives the same vault on both devices")
    func directions() throws {
        for seed in Self.seeds {
            let run = try Self.run(seed, clocksAgree: true)
            guard run.plan.conflicts.isEmpty else { continue }
            let reverse = try run.theirs.mergePlan(with: run.mine, base: run.base)
            #expect(reverse.conflicts.isEmpty, "seed \(seed)")
            let one = try run.database(), two = try reverse.merged(recycleBinName: "Bin", now: Fixture.now).database
            #expect(one.liveUUIDs == two.liveUUIDs, "seed \(seed)")
            Database.forEachGroup(one.root) { group in
                for entry in group.entries {
                    #expect(two.parent(ofEntry: entry.uuid) == group.uuid, "seed \(seed)")
                    #expect(two.firstEntry(entry.uuid).map(Fixture.title) == Fixture.title(entry), "seed \(seed)")
                }
            }
        }
    }

    /// Names and bytes of the attachments of each version, by title: a title names one version (`edit`).
    static func attachments(_ databases: Database...) -> [String: Set<[UInt8]>] {
        var contents: [String: Set<[UInt8]>] = [:]
        for database in databases {
            Database.forEachGroup(database.root) { group in
                Database.forEachItem(group.entries) { item in
                    contents[Fixture.title(item)] = Set(item.binaries.map { binary in
                        Array(binary.key.utf8) + [0] + (database.binary(binary)?.content ?? Array("dangling".utf8))
                    })
                }
            }
        }
        return contents
    }

    @Test("Each version of the merged vault has the attachments it had in its source, before and after the pool is compacted")
    func attachments() throws {
        for seed in Self.seeds {
            let run = try Self.run(seed)
            let expected = Self.attachments(run.mine, run.theirs)
            for choices in [[:], Self.choices(run.plan, seed: seed)] {
                var merged = try run.plan.merged(choices: choices, recycleBinName: "Bin", now: Fixture.now).database
                for _ in 0..<2 {
                    for (title, contents) in Self.attachments(merged) {
                        #expect(contents == expected[title], "seed \(seed): \(title)")
                    }
                    merged.compactPool()
                }
            }
        }
    }

    // MARK: Hostile input

    @Test("Repeated UUIDs: nothing is dropped, a group and an entry that share one stay apart")
    func repeatedUUIDs() throws {
        var start = Fixture.base()
        start.root.groups[1].entries = [Fixture.entry(11, "second E"), Fixture.entry(1, "entry with G's UUID")]
        start.root.groups.append(Fixture.group(3, "second S", entries: [Fixture.entry(14, "inside")]))
        start.root.groups.append(Fixture.group(0, "root's UUID", entries: [Fixture.entry(15, "deep")]))
        let run = try MergeRun(from: start, mine: { try $0.retitle(12, "F2", at: 5) }, theirs: { database in
            database.root.groups[1].entries[0].fields = [EntryField(key: "Title", value: .plain("changed"))]
            database.root.groups[1].entries[0].times?.lastModification = Fixture.at(4)
        })
        #expect(run.plan.conflicts.isEmpty)
        #expect(run.plan.changes.contains { $0.subject == .object(.entry(Fixture.id(11)), occurrence: 1) && $0.from == .theirs })
        let merged = try run.database()
        #expect(Self.sortedTitles(merged) == ["D", "E", "F2", "changed", "deep", "entry with G's UUID", "inside"])
        var groups = 0
        Database.forEachGroup(merged.root) { _ in groups += 1 }
        #expect(groups == 6)
        // One of the two deleted there: which one cannot be told, so nothing goes.
        let removed = try MergeRun(from: start, theirs: { $0.root.groups[1].entries.removeFirst() }).database()
        #expect(Self.sortedTitles(removed).count == 7)
        // A deletion logged for that UUID names none of the two while the other is there.
        let logged = try MergeRun(from: start, theirs: { database in
            database.root.groups[1].entries.removeFirst()
            database.deletedObjects = [DeletedObject(uuid: Fixture.id(11), deletionTime: Fixture.at(7))]
        })
        #expect(logged.plan.conflicts.isEmpty)
        #expect(Self.sortedTitles(try logged.database()).count == 7)
    }

    static func sortedTitles(_ database: Database) -> [String] {
        var titles: [String] = []
        Database.forEachGroup(database.root) { titles += $0.entries.map(Fixture.title) }
        return titles.sorted()
    }

    @Test("Extreme times and references, absent times: no crash, nothing lost", arguments: [Int64.min, -1, 0, Int64.max, nil])
    func extremes(seconds: Int64?) throws {
        let time = seconds.map(KDBXTimestamp.init(secondsSinceYearOne:))
        let extreme = Times(creation: time, lastModification: time, lastAccess: time, usageCount: .max, locationChanged: time)
        let run = try MergeRun(mine: { database in
            try database.rewrite(11) { $0.fields[0].value = .plain("m"); $0.times = time == nil ? nil : extreme }
            try database.rewrite(12) { $0.binaries = [Int.max, -1, 1].map { EntryBinary(key: String($0), ref: $0) } }
            database.binaries = [InnerBinary(flags: 0, content: [1])]
            database.root.groups[1].times = extreme
            database.root.groups[1].name = "m"
        }, theirs: { database in
            try database.rewrite(11) { $0.fields[0].value = .plain("t"); $0.times = extreme }
            database.binaries = [InnerBinary(flags: 0, content: [2]), InnerBinary(flags: 0, content: [3])]
            database.root.groups[1].name = "t"
            database.deletedObjects = [DeletedObject(uuid: Fixture.id(12), deletionTime: time)]
        })
        for side in [nil, .mine, .theirs] as [MergeSide?] {
            let merged = try run.database(side)
            #expect(Self.titles(try #require(merged.firstEntry(Fixture.id(11)))).isSuperset(of: ["m", "t"]))
            // Dangling references stay dangling.
            #expect(merged.firstEntry(Fixture.id(12))?.binaries.allSatisfy { merged.binary($0) == nil } == true)
        }
    }

    @Test("A tree and a history as deep as a file can be, on a 512 KiB stack")
    func deep() throws {
        // Freeing a value takes one stack frame per level, merge or not: the test makes, checks and frees its vaults on a deep
        // stack, since its own thread has 512 KiB on macOS. Only the merge runs on the small one.
        let deep = try KDBXSaveTests.onStack(bytes: 64 << 20) { try Self.mergeDeep() }
        #expect(deep.conflicts == 1)
        #expect(deep.title == "t")
        #expect(deep.hasEveryObject)
        #expect(deep.deepestItem == ["m", "t"])
        // They differ at the bottom only: both stay.
        #expect(deep.deepElements == 2)
    }

    @Test("The merged vault saves and reads back, attachments and history included")
    func savesAndReadsBack() throws {
        for seed in 0..<12 {
            var merged = try Self.run(seed).database()
            merged.saveSettings = try KDBXSaveTests.settings()
            let read = try KDBXDatabase.reopened(merged, key: KDBXSaveTests.key())
            #expect(Fixture.text(read) == Fixture.text(merged), "seed \(seed)")
        }
    }
}

extension MergePropertyTests {
    private static func mergeDeep() throws -> DeepMergeResult {
        let box: DeepMergeBox = {
            var chain = Fixture.group(2_000, "deepest", entries: [Fixture.entry(1_000, "bottom")])
            for number in 0..<4_094 {
                var parent = Fixture.group(3_000 + number, "")
                parent.groups = [chain]
                chain = parent
            }
            var database = Fixture.base()
            database.root.groups.append(chain)
            // The reader keeps the history of a history item: as deep.
            var nested = Fixture.entry(12, "F")
            nested.binaries = [EntryBinary(key: "f", ref: 0)]
            for _ in 0..<4_000 {
                var item = Fixture.entry(12, "F")
                item.history = [nested]
                nested = item
            }
            database.root.groups[0].entries[1] = nested
            return DeepMergeBox(database)
        }()
        // The small thread may let go of the box last, after its answer: emptied here, it has nothing deep left to free.
        defer { (box.database, box.others, box.plan) = (Fixture.base(), [], nil) }
        // Unknown content of both sides at the bottom of that history, and a pool that moves the reference there.
        var tagged = [box.database, box.database]
        for (index, tag) in ["m", "t"].enumerated() {
            var fragment = XMLFragment(name: tag, attributes: [], content: [])
            for _ in 0..<4_000 { fragment = XMLFragment(name: "x", attributes: [], content: [.element(fragment)]) }
            tagged[index].meta.unknown.elements = [UnknownXMLElement(container: "", position: 0, fragment: fragment)]
            tagged[index].binaries = [InnerBinary(flags: 0, content: Array(tag.utf8)), InnerBinary(flags: 0, content: [1])]
            tagged[index].root.groups[0].entries[1] = ImportContext.rewritingItems(tagged[index].root.groups[0].entries[1]) { item in
                guard !item.binaries.isEmpty else { return }
                item.binaries[0].ref = 1
                item.unknown = MergeUnknownTests.unknown([tag])
            }
        }
        box.others = tagged
        let expected = box.database.liveUUIDs
        let count = try KDBXSaveTests.onSmallStack { () -> Int in
            let start = box.database
            var mine = box.others[0], theirs = box.others[1]
            try mine.retitle(1_000, "m", at: 3)
            try theirs.retitle(1_000, "t", at: 5)
            let plan = try mine.mergePlan(with: theirs, base: start)
            box.database = try plan.merged(recycleBinName: "", now: Fixture.now).database
            box.others += [start, mine, theirs]
            box.plan = plan
            return plan.conflicts.count
        }
        var deepest: [String] = []
        Database.forEachItem([box.database.root.groups[0].entries[1]]) { deepest += MergeUnknownTests.names($0.unknown) }
        return DeepMergeResult(conflicts: count, title: Fixture.title(box.database, 1_000),
                               hasEveryObject: box.database.liveUUIDs == expected, deepestItem: deepest,
                               deepElements: box.database.meta.unknown.elements.count)
    }
}

/// What the test checks on its own thread, so that a failure is its own.
private struct DeepMergeResult {
    let conflicts: Int
    let title: String?
    let hasEveryObject: Bool
    /// The unknown elements at the bottom of the deep history.
    let deepestItem: [String]
    /// How many unknown elements of 4 000 levels the settings have.
    let deepElements: Int
}

/// What the thread with a small stack leaves to the deep one to free.
private final class DeepMergeBox: @unchecked Sendable {
    var database: Database
    var others: [Database] = []
    var plan: MergePlan?
    init(_ database: Database) { self.database = database }
}
