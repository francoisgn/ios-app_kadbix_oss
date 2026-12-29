// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit
import Testing

/// LOT-016: unknown XML (plugin data) is never lost by a merge, on any object of the model (KDBX-NOTES G4, G35).
@Suite("Merge: unknown XML")
struct MergeUnknownTests {
    typealias Fixture = MergeFixture

    static func element(_ name: String) -> UnknownXMLElement {
        UnknownXMLElement(container: "", position: 0, fragment: XMLFragment(name: name, attributes: [], content: [.text(name)]))
    }

    /// `elements` by name; `attributes` as "name=value", on the object itself.
    static func unknown(_ elements: [String] = [], _ attributes: [String] = []) -> UnknownXML {
        var unknown = UnknownXML()
        unknown.elements = elements.map(element)
        unknown.attributes = attributes.map { text in
            let parts = text.split(separator: "=").map(String.init)
            return UnknownXMLAttribute(element: "", name: parts[0], value: parts[1])
        }
        return unknown
    }

    static func names(_ unknown: UnknownXML) -> [String] { unknown.elements.map(\.fragment.name).sorted() }
    static func values(_ unknown: UnknownXML) -> [String] { unknown.attributes.map { $0.name + "=" + $0.value }.sorted() }

    // MARK: Every object

    /// A vault with one object of every kind that keeps unknown XML, each with an element and an attribute of its own.
    static func full() throws -> (database: Database, tags: [String: String]) {
        var database = Fixture.base()
        database.binaries = [InnerBinary(flags: 0, content: [1])]
        database.meta.memoryProtection = MemoryProtection(protectPassword: true)
        database.meta.customData = [CustomDataItem(key: "k", value: "v", lastModificationTime: Fixture.at(0))]
        database.meta.customIcons = [CustomIcon(uuid: Fixture.id(90), data: [1], lastModificationTime: Fixture.at(0))]
        database.deletedObjects = [DeletedObject(uuid: Fixture.id(80), deletionTime: Fixture.at(0))]
        database.root.groups[0].customData = [CustomDataItem(key: "k", value: "v")]
        try database.rewrite(11) { entry in
            entry.customIconUUID = Fixture.id(90)
            entry.fields.append(EntryField(key: "Notes", value: .plain("")))
            entry.binaries = [EntryBinary(key: "f", ref: 0)]
            entry.customData = [CustomDataItem(key: "k", value: "v")]
            entry.autoType = AutoType(associations: [AutoTypeAssociation(window: "w", keystrokeSequence: "s")])
            // The reader keeps a history item's own history.
            var item = entry, inner = entry
            inner.fields[0].value = .plain("inner")
            item.fields[0].value = .plain("item")
            item.history = [inner]
            entry.history = [item]
        }
        var tags: [String: String] = [:]
        visit(&database) { path, unknown in
            tags[path] = "u\(tags.count)"
            unknown = Self.unknown([tags[path] ?? ""], ["a=" + (tags[path] ?? "")])
        }
        return (database, tags)
    }

    /// Every object of the model that keeps unknown XML, named by where it is.
    static func visit(_ database: inout Database, _ body: (String, inout UnknownXML) -> Void) {
        func each<Item: KeepsUnknownXML>(_ items: inout [Item], _ path: String) {
            for index in items.indices { body("\(path)[\(index)]", &items[index].unknown) }
        }
        func visit(_ entry: inout Entry, _ path: String) {
            body(path, &entry.unknown)
            if entry.times != nil { body(path + "/times", &entry.times!.unknown) } // swiftlint:disable:this force_unwrapping
            for index in entry.fields.indices { body(path + "/" + entry.fields[index].key, &entry.fields[index].unknown) }
            each(&entry.binaries, path + "/binaries")
            each(&entry.customData, path + "/customData")
            if var autoType = entry.autoType {
                body(path + "/autoType", &autoType.unknown)
                each(&autoType.associations, path + "/associations")
                entry.autoType = autoType
            }
            for index in entry.history.indices { visit(&entry.history[index], path + "/" + Fixture.title(entry.history[index])) }
        }
        func visit(_ group: inout Group, _ path: String) {
            let path = path + "/" + group.uuid.uuidString.suffix(2)
            body(path, &group.unknown)
            if group.times != nil { body(path + "/times", &group.times!.unknown) } // swiftlint:disable:this force_unwrapping
            each(&group.customData, path + "/customData")
            for index in group.entries.indices { visit(&group.entries[index], path + "/" + group.entries[index].uuid.uuidString.suffix(2)) }
            for index in group.groups.indices { visit(&group.groups[index], path) }
        }
        body("file", &database.unknown)
        body("meta", &database.meta.unknown)
        if database.meta.memoryProtection != nil {
            body("protection", &database.meta.memoryProtection!.unknown) // swiftlint:disable:this force_unwrapping
        }
        each(&database.meta.customData, "meta/customData")
        each(&database.meta.customIcons, "meta/icons")
        each(&database.deletedObjects, "deleted")
        visit(&database.root, "")
    }

    /// As an app that keeps nothing unknown saves the vault: without the elements that then say nothing either.
    static func strip(_ database: inout Database) throws {
        visit(&database) { $1 = UnknownXML() }
        try database.rewrite(11) { entry in
            entry.fields.removeAll { $0.key == "Notes" }
            entry.binaries.reverse()
        }
    }

    @Test("An app that keeps no unknown XML saved one side: every object of the model has its own back",
          arguments: [MergeSide.mine, .theirs], [true, false])
    func everyObject(stripped: MergeSide, knowsBase: Bool) throws {
        let (start, tags) = try Self.full()
        // The visit reaches all of them: none is left empty.
        let dump = ModelDump.text(start)
        #expect(dump.components(separatedBy: "Unknown(").count - 1 == tags.count && !dump.contains("Unknown([],[])"))
        // Saved only: what the user sees is the same, so nothing to ask and no change to show.
        let saved: MergeRun.Edit = { try Self.strip(&$0) }
        let same = try stripped == .mine
            ? MergeRun(from: start, knowsBase: knowsBase, mine: saved) : MergeRun(from: start, knowsBase: knowsBase, theirs: saved)
        #expect(same.plan.conflicts.isEmpty && same.plan.changes.isEmpty)
        #expect(Self.missing(tags, in: try same.database()).isEmpty)
        // Edited too, everywhere it can be, so that this side is taken.
        let edited: MergeRun.Edit = { database in
            try Self.strip(&database)
            try database.rewrite(11) { entry in
                entry.fields[0].value = .plain("new")
                entry.customData[0].value = "new"
                entry.times?.lastModification = Fixture.at(5)
            }
            try database.rename(1, "new", at: 5)
            database.root.groups[0].customData[0].value = "new"
            (database.meta.customData[0].value, database.meta.customData[0].lastModificationTime) = ("new", Fixture.at(5))
            (database.meta.customIcons[0].data, database.meta.customIcons[0].lastModificationTime) = ([2], Fixture.at(5))
            (database.meta.color, database.meta.settingsChanged, database.meta.memoryProtection) = ("#FF0000", Fixture.at(5), nil)
            database.deletedObjects[0].deletionTime = Fixture.at(5)
        }
        let run = try stripped == .mine
            ? MergeRun(from: start, knowsBase: knowsBase, mine: edited) : MergeRun(from: start, knowsBase: knowsBase, theirs: edited)
        let merged = try run.database()
        #expect(Fixture.title(merged, 11) == "new" && merged.root.groups[0].name == "new" && merged.meta.color == "#FF0000")
        #expect(merged.meta.customData[0].value == "new" && merged.meta.customIcons[0].data == [2])
        #expect(Self.missing(tags, in: merged).isEmpty)
    }

    /// The objects of `tags` that do not have exactly their own element and attribute.
    static func missing(_ tags: [String: String], in database: Database) -> [String] {
        var found: [String: UnknownXML] = [:], database = database
        visit(&database) { found[$0] = $1 }
        return tags.filter { path, tag in
            found[path].map { names($0) != [tag] || values($0) != ["a=" + tag] } ?? true
        }.keys.sorted()
    }

    @Test("Both sides added something to the same object: both are kept, whatever the object")
    func bothSides() throws {
        let (start, tags) = try Self.full()
        func add(_ tag: String) -> MergeRun.Edit {
            { database in
                Self.visit(&database) { _, unknown in
                    unknown.elements.append(Self.element(tag))
                    unknown.attributes += Self.unknown([], [tag + "=1"]).attributes
                }
            }
        }
        for knowsBase in [true, false] {
            let run = try MergeRun(from: start, knowsBase: knowsBase, mine: add("m"), theirs: add("t"))
            #expect(run.plan.conflicts.isEmpty && run.plan.changes.isEmpty)
            var merged = try run.database()
            Self.visit(&merged) { path, unknown in
                #expect(Self.names(unknown) == ["m", "t", tags[path] ?? ""], "\(path)")
                #expect(Self.values(unknown) == ["a=" + (tags[path] ?? ""), "m=1", "t=1"], "\(path)")
            }
        }
    }

    // MARK: Three-way rule

    /// Names of elements, or attributes when they hold "=".
    struct Case: Sendable {
        let base: [String]?, mine: [String], theirs: [String], merged: [String]
    }

    @Test("Occurrences count, an attribute has one value, and what one side removed since the base goes", arguments: [
        // The same element once more on one side.
        Case(base: ["x"], mine: ["x"], theirs: ["x", "x"], merged: ["x", "x"]),
        Case(base: ["x"], mine: ["x", "x"], theirs: ["x"], merged: ["x", "x"]),
        Case(base: nil, mine: ["x"], theirs: ["x", "x"], merged: ["x", "x"]),
        Case(base: ["x"], mine: ["x", "x"], theirs: ["x", "x", "x"], merged: ["x", "x", "x"]),
        // One of them, or another element, removed on purpose: the side still has unknown content.
        Case(base: ["x", "x"], mine: ["x"], theirs: ["x", "x"], merged: ["x"]),
        Case(base: ["x", "y"], mine: ["x", "y"], theirs: ["x"], merged: ["x"]),
        Case(base: ["x", "y"], mine: ["x", "y", "z"], theirs: ["x"], merged: ["x", "z"]),
        Case(base: nil, mine: ["x", "y"], theirs: ["x"], merged: ["x", "y"]),
        // All of it gone: an app that does not know it.
        Case(base: ["x", "a=1"], mine: ["x", "a=1"], theirs: [], merged: ["a=1", "x"]),
        Case(base: ["x", "a=1"], mine: [], theirs: ["x", "a=2"], merged: ["a=2", "x"]),
        // Attributes: the side that changed it, and mine when both did (the same time).
        Case(base: ["a=1"], mine: ["a=1"], theirs: ["a=2"], merged: ["a=2"]),
        Case(base: ["a=1"], mine: ["a=2"], theirs: ["a=1"], merged: ["a=2"]),
        Case(base: ["a=1"], mine: ["a=2"], theirs: ["a=3"], merged: ["a=2"]),
        Case(base: nil, mine: ["a=m"], theirs: ["a=t"], merged: ["a=m"]),
        Case(base: nil, mine: ["a=m", "b=1"], theirs: ["a=t", "c=1"], merged: ["a=m", "b=1", "c=1"]),
        Case(base: ["a=1", "b=1"], mine: ["b=1"], theirs: ["a=1", "b=1"], merged: ["b=1"]),
        // Removed here, changed there: the change stays.
        Case(base: ["a=1", "b=1"], mine: ["b=1"], theirs: ["a=2", "b=1"], merged: ["a=2", "b=1"])
    ])
    func rule(_ item: Case) throws {
        func fill(_ content: [String]) -> MergeRun.Edit {
            let unknown = Self.unknown(content.filter { !$0.contains("=") }, content.filter { $0.contains("=") })
            return { database in
                database.meta.unknown = unknown
                try database.rewrite(11) { $0.fields[0].unknown = unknown }
            }
        }
        var start = Fixture.base()
        try fill(item.base ?? [])(&start)
        let run = try MergeRun(from: start, knowsBase: item.base != nil, mine: fill(item.mine), theirs: fill(item.theirs))
        #expect(run.plan.conflicts.isEmpty)
        let merged = try run.database()
        for unknown in [merged.meta.unknown, try #require(merged.firstEntry(Fixture.id(11))).fields[0].unknown] {
            #expect((Self.names(unknown) + Self.values(unknown)).sorted() == item.merged)
        }
        // Merged again: the same.
        let again = try merged.mergePlan(with: run.theirs, base: run.theirs).merged(recycleBinName: "", now: Fixture.now).database
        #expect(ModelDump.text(again) == ModelDump.text(merged))
    }

    @Test("An attribute that differs on both sides does not prevent the save")
    func attributesSave() throws {
        var (start, _) = try Self.full()
        start.saveSettings = try KDBXSaveTests.settings()
        let run = try MergeRun(from: start, knowsBase: false,
                               mine: { Self.visit(&$0) { $1.attributes[0].value = "m" } },
                               theirs: { Self.visit(&$0) { $1.attributes[0].value = "t" } })
        let merged = try run.database()
        let read = try KDBXDatabase.reopened(merged, key: KDBXSaveTests.key())
        var count = 0, copy = read
        Self.visit(&copy) { count += Self.values($1) == ["a=m"] ? 1 : 0 }
        #expect(count == (try Self.full()).tags.count)
    }

    // MARK: Lists that pair by more than their place

    @Test("Items are paired by their key, not their place, and a key that repeats by its rank")
    func pairing() throws {
        let run = try MergeRun(knowsBase: false, mine: { database in
            try database.rewrite(11) { $0.fields += ["a", "b", "b"].map { EntryField(key: $0, value: .plain($0)) } }
        }, theirs: { database in
            try database.rewrite(11) { entry in
                entry.fields += ["b", "b", "a"].map { EntryField(key: $0, value: .plain($0)) }
                for index in 1...3 { entry.fields[index].unknown = Self.unknown(["\(index)"]) }
            }
        })
        let entry = try #require(try run.database().firstEntry(Fixture.id(11)))
        #expect(entry.fields.map(\.key) == ["Title", "a", "b", "b"])
        #expect(entry.fields.map { Self.names($0.unknown) } == [[], ["3"], ["1"], ["2"]])
    }

    @Test("Deletion rows: the latest time, and the unknown content of every row for the object", arguments: [(5, 7), (7, 5)])
    func deletionRows(mine: Int, theirs: Int) throws {
        func rows(_ hour: Int, _ names: String...) -> MergeRun.Edit {
            { database in
                database.deletedObjects = names.map {
                    DeletedObject(uuid: Fixture.id(80), deletionTime: Fixture.at(hour), unknown: Self.unknown([$0]))
                }
            }
        }
        let run = try MergeRun(mine: rows(mine, "m", "n"), theirs: rows(theirs, "t"))
        let row = try #require(try run.database().deletedObjects.first)
        #expect(row.deletionTime == Fixture.at(7))
        #expect(Self.names(row.unknown) == ["m", "n", "t"])
    }

    @Test("The same history version on both sides keeps the unknown content of both", arguments: [true, false])
    func history(edited: Bool) throws {
        var start = Fixture.base()
        try start.retitle(11, "E2", at: 1)
        func tag(_ name: String) -> MergeRun.Edit {
            { database in
                try database.rewrite(11) { entry in
                    entry.history[0].unknown = Self.unknown([name])
                    entry.history[0].fields[0].unknown = Self.unknown([name])
                }
            }
        }
        let run = try MergeRun(from: start, mine: tag("m"), theirs: { database in
            try tag("t")(&database)
            if edited { try database.retitle(11, "E3", at: 5) }
        })
        let item = try #require(try run.database().firstEntry(Fixture.id(11))?.history.first)
        #expect(Fixture.title(item) == "E")
        #expect(Self.names(item.unknown) == ["m", "t"] && Self.names(item.fields[0].unknown) == ["m", "t"])
    }
}

extension MergeUnknownTests {
    @Test("On random vaults: unknown XML of both versions is on each entry both have, attributes once, and merging again changes nothing")
    func unknownContent() throws {
        func tag(_ database: inout Database, _ tag: String) {
            Self.visit(&database) { $1 = Self.unknown([tag, "both"], ["a=" + tag, tag + "=1"]) }
        }
        for seed in MergePropertyTests.seeds.prefix(100) {
            let run = try MergePropertyTests.run(seed)
            var mine = run.mine, theirs = run.theirs
            tag(&mine, "m")
            tag(&theirs, "t")
            var merged = try mine.mergePlan(with: theirs, base: nil).merged(recycleBinName: "Bin", now: Fixture.now).database
            let twice = try merged.mergePlan(with: theirs, base: theirs).merged(recycleBinName: "Bin", now: Fixture.at(200)).database
            #expect(ModelDump.text(twice) == ModelDump.text(merged), "seed \(seed)")
            Self.visit(&merged) { path, unknown in
                #expect(Set(unknown.attributes.map(\.name)).count == unknown.attributes.count, "seed \(seed): \(path)")
            }
            Database.forEachGroup(merged.root) { group in
                for entry in group.entries where mine.firstEntry(entry.uuid) != nil && theirs.firstEntry(entry.uuid) != nil {
                    for unknown in [entry.unknown, entry.fields[0].unknown, entry.times?.unknown ?? UnknownXML()] {
                        #expect(Self.names(unknown) == ["both", "m", "t"], "seed \(seed)")
                    }
                }
            }
        }
    }
}

extension MergeUnknownTests {
    @Test("Deletion rows: what one side removed since the base goes")
    func deletionRowsBase() throws {
        func rows(_ names: String...) -> [DeletedObject] {
            [DeletedObject(uuid: Fixture.id(80), deletionTime: Fixture.at(1), unknown: Self.unknown(names, ["a=" + names[0]]))]
        }
        var start = Fixture.base()
        start.deletedObjects = rows("x", "y")
        for run in [try MergeRun(from: start, theirs: { $0.deletedObjects = rows("y") }),
                    try MergeRun(from: start, mine: { $0.deletedObjects = rows("y") })] {
            let row = try #require(try run.database().deletedObjects.first)
            #expect(Self.names(row.unknown) == ["y"] && Self.values(row.unknown) == ["a=y"])
        }
    }

    // MARK: Namespaces

    private static let declaration = "xmlns:p=urn:p"

    /// `KeePassFile` declares `p`, and entry 11 has an element that uses it.
    private static func prefixed() throws -> Database {
        var database = Fixture.base()
        database.saveSettings = try KDBXSaveTests.settings()
        database.unknown = unknown([], [declaration, "b=1"])
        try database.rewrite(11) { $0.unknown = unknown(["p:x"]) }
        return database
    }

    @Test("A namespace declaration stays: what one side still holds may use it", arguments: [MergeSide.mine, .theirs])
    func declarations(removed: MergeSide) throws {
        let remove: MergeRun.Edit = { database in
            database.unknown = Self.unknown([], ["b=1"])
            try database.rewrite(11) { $0.unknown = UnknownXML() }
        }
        let run = try removed == .mine ? MergeRun(from: Self.prefixed(), mine: remove) : MergeRun(from: Self.prefixed(), theirs: remove)
        let read = try KDBXDatabase.reopened(try run.database(), key: KDBXSaveTests.key())
        #expect(Self.values(read.unknown) == ["b=1", Self.declaration])
        #expect(Self.names(try #require(read.firstEntry(Fixture.id(11))).unknown) == ["p:x"])
    }

    /// The limit of #390, not a wanted behaviour. A prefix without its declaration is an error for the parser of Linux, which reads
    /// the save back; the parser of Apple platforms accepts it, so the file is saved, and another app may refuse it.
    @Test("An entry moved out of the group that declares its prefix: nothing is lost, but Linux refuses the save (#390)")
    func declarationLeftBehind() throws {
        var start = try Self.prefixed()
        start.unknown = UnknownXML()
        start.root.groups[0].unknown = Self.unknown([], [Self.declaration])
        _ = try KDBXDatabase.reopened(start, key: KDBXSaveTests.key())
        // The same without a merge.
        var moved = start
        try moved.moveEntry(11, to: 2, at: 5)
        let merged = try MergeRun(from: start, theirs: { try $0.moveEntry(11, to: 2, at: 5) }).database()
        for database in [moved, merged] {
            #if canImport(Darwin)
            let read = try KDBXDatabase.reopened(database, key: KDBXSaveTests.key())
            #expect(Self.names(try #require(read.firstEntry(Fixture.id(11))).unknown) == ["p:x"])
            #else
            #expect {
                try KDBXDatabase.save(database, key: KDBXSaveTests.key(), options: .tests())
            } throws: { error in
                if case .verification? = error as? KDBXSaveError { return true }
                return false
            }
            #endif
        }
    }
}
