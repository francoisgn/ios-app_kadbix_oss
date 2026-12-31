// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit
import Testing

/// LOT-016: settings, icons, attachments, custom data, unknown content, and what is refused.
@Suite("Merge: settings and contents")
struct MergeSettingTests {
    typealias Fixture = MergeFixture

    @Test("Another vault is refused, and a base that is another vault")
    func refusals() throws {
        let mine = Fixture.base()
        var other = Fixture.base()
        other.root.uuid = Fixture.id(99)
        #expect(throws: DatabaseMergeError.differentDatabase(mine: Fixture.id(0), theirs: Fixture.id(99))) {
            try mine.mergePlan(with: other, base: mine)
        }
        #expect(throws: DatabaseMergeError.unrelatedBase) { try mine.mergePlan(with: mine, base: other) }
        let plan = try mine.mergePlan(with: mine, base: nil)
        #expect(plan.conflicts.isEmpty && plan.changes.isEmpty)
        let id = MergeConflictID(subject: .entry(Fixture.id(11)), aspect: .content)
        #expect(throws: DatabaseMergeError.unknownConflict(id)) {
            try plan.merged(choices: [id: .mine], recycleBinName: "", now: Fixture.now)
        }
    }

    @Test("Each setting is merged by its own time; changed on both sides it is a conflict")
    func ownTimes() throws {
        let run = try MergeRun(mine: { database in
            (database.meta.databaseName, database.meta.databaseNameChanged) = ("mine", Fixture.at(5))
            (database.meta.defaultUserName, database.meta.defaultUserNameChanged) = ("me", Fixture.at(2))
        }, theirs: { database in
            (database.meta.databaseName, database.meta.databaseNameChanged) = ("theirs", Fixture.at(3))
            (database.meta.databaseDescription, database.meta.databaseDescriptionChanged) = ("text", Fixture.at(3))
        })
        #expect(run.plan.conflicts.map(\.subject) == [.setting(.name)])
        let merged = try run.database().meta
        #expect(merged.databaseName == "mine" && merged.databaseDescription == "text" && merged.defaultUserName == "me")
        let chosen = try run.database(.theirs).meta
        #expect(chosen.databaseName == "theirs")
        #expect(MergeTime(chosen.databaseNameChanged) > MergeTime(Fixture.at(5)))
    }

    @Test("The general settings go together, by the time settings were changed")
    func generalSettings() throws {
        let run = try MergeRun(theirs: { database in
            database.meta.historyMaxItems = 3
            database.meta.color = "#FF0000"
            database.meta.settingsChanged = Fixture.at(3)
        })
        #expect(run.plan.changes == [MergeChange(subject: .setting(.general), kind: .edited, from: .theirs)])
        let merged = try run.database().meta
        #expect(merged.historyMaxItems == 3 && merged.color == "#FF0000" && merged.settingsChanged == Fixture.at(3))
    }

    @Test("The plan says which side changed the master key last, and its reminder follows")
    func keyChange() throws {
        #expect(try MergeRun().plan.keyChange == nil)
        let run = try MergeRun(mine: { $0.meta.masterKeyChanged = Fixture.at(3) }, theirs: { database in
            database.meta.masterKeyChanged = Fixture.at(5)
            database.meta.masterKeyChangeForceOnce = true
        })
        #expect(run.plan.keyChange == .theirs)
        let merged = try run.database().meta
        #expect(merged.masterKeyChanged == Fixture.at(5) && merged.masterKeyChangeForceOnce == true)
    }

    @Test("Cipher and KDF cost changed there are taken; a new salt is no change; a side that can be saved is never lost")
    func encryption() throws {
        func settings(rounds: UInt64, salt: UInt8) throws -> KDBXSaveSettings {
            KDBXSaveSettings(cipher: .aes256, compression: .gzip, kdfParameters: try VariantDictionary(items: [
                .init(key: "$UUID", value: .bytes(KDFParameters.aesKDFUUID)), .init(key: "R", value: .uint64(rounds)),
                .init(key: "S", value: .bytes([UInt8](repeating: salt, count: 32)))
            ]))
        }
        var start = Fixture.base()
        start.saveSettings = try settings(rounds: 1, salt: 1)
        let salted = try settings(rounds: 1, salt: 2), costlier = try settings(rounds: 9, salt: 3)
        #expect(try MergeRun(from: start, theirs: { $0.saveSettings = salted }).plan.changes.isEmpty)
        let run = try MergeRun(from: start, theirs: { $0.saveSettings = costlier })
        #expect(run.plan.changes == [MergeChange(subject: .setting(.encryption), kind: .edited, from: .theirs)])
        #expect(try run.database().saveSettings?.kdfParameters == costlier.kdfParameters)
        let unwritable = try MergeRun(from: start, theirs: { $0.saveSettings = nil })
        #expect(unwritable.plan.conflicts.isEmpty)
        #expect(try unwritable.database().saveSettings != nil)
    }

    @Test("Custom data of the vault: added on both, changed on one or both, removed here; absent there without a trace, it stays")
    func customData() throws {
        func item(_ key: String, _ value: String, _ hours: Int) -> CustomDataItem {
            CustomDataItem(key: key, value: value, lastModificationTime: Fixture.at(hours))
        }
        var start = Fixture.base()
        start.meta.customData = [item("both", "0", 0), item("one", "0", 0), item("gone", "0", 0), item("absent", "0", 0)]
        let run = try MergeRun(from: start, mine: { database in
            database.meta.customData = [item("both", "m", 5), item("one", "0", 0), item("absent", "0", 0), item("mine", "m", 1)]
        }, theirs: { database in
            database.meta.customData = [item("both", "t", 3), item("one", "t", 3), item("gone", "0", 0), item("theirs", "t", 1)]
        })
        #expect(run.plan.conflicts.map(\.subject) == [.setting(.customData("both"))])
        let merged = try run.database().meta.customData.map { $0.key + $0.value }
        #expect(Set(merged) == ["bothm", "onet", "minem", "theirst", "absent0"] && merged.count == 5)
    }

    @Test("Icons of both sides are there; one deleted there goes only when nothing uses it")
    func icons() throws {
        var start = Fixture.base()
        start.meta.customIcons = [CustomIcon(uuid: Fixture.id(40), data: [1]), CustomIcon(uuid: Fixture.id(41), data: [2])]
        let run = try MergeRun(from: start, mine: { database in
            try database.rewrite(11) { $0.customIconUUID = Fixture.id(41); $0.times?.lastModification = Fixture.at(2) }
            database.meta.customIcons.append(CustomIcon(uuid: Fixture.id(42), data: [3]))
        }, theirs: { database in
            database.meta.customIcons = [CustomIcon(uuid: Fixture.id(43), data: [4])]
            database.deletedObjects = [40, 41].map { DeletedObject(uuid: Fixture.id($0), deletionTime: Fixture.at(1)) }
        })
        let merged = try run.database()
        #expect(Set(merged.meta.customIcons.map(\.uuid)) == [Fixture.id(41), Fixture.id(42), Fixture.id(43)])
        #expect(merged.deletedObjects.map(\.uuid) == [Fixture.id(40)])
    }

    @Test("An icon given another image there edits no entry that shows it")
    func iconImageReplaced() throws {
        var start = Fixture.base()
        start.meta.customIcons = [CustomIcon(uuid: Fixture.id(40), data: [1], lastModificationTime: Fixture.at(0))]
        for number in [11, 12] { try start.rewrite(number) { $0.customIconUUID = Fixture.id(40) } }
        let run = try MergeRun(from: start, theirs: { database in
            database.meta.customIcons = [CustomIcon(uuid: Fixture.id(40), data: [2], lastModificationTime: Fixture.at(3))]
        })
        #expect(run.plan.changes == [MergeChange(subject: .setting(.icon(Fixture.id(40))), kind: .edited, from: .theirs)])
        #expect(run.plan.conflicts.isEmpty)
        #expect(try run.database().meta.customIcons.map(\.data) == [[2]])
    }

    @Test("Attachments, tags, custom data and unknown content come with their version, also into the history")
    func contents() throws {
        func fill(_ database: inout Database, _ name: String, at hours: Int) throws {
            var entry = try #require(database.firstEntry(Fixture.id(11)))
            entry.binaries = [EntryBinary(key: "f", ref: database.attachmentReference(Array(name.utf8), protectInMemory: false))]
            entry.tags = name
            entry.customData = [CustomDataItem(key: "k", value: name)]
            entry.fields[0].unknown.attributes = [UnknownXMLAttribute(element: "Value", name: "x", value: name)]
            try database.update(entry, now: Fixture.at(hours))
        }
        func check(_ entry: Entry, _ name: String, in database: Database) {
            #expect(entry.binaries.first.flatMap { database.binary($0)?.content } == Array(name.utf8))
            #expect(entry.tags == name && entry.customData.first?.value == name)
            #expect(entry.fields.first?.unknown.attributes.first?.value == name)
        }
        let run = try MergeRun(mine: { try fill(&$0, "m", at: 3) }, theirs: { database in
            _ = database.attachmentReference([9], protectInMemory: false) // shifts the references of this side
            try fill(&database, "t", at: 5)
        })
        for (side, other) in [("t", "m"), ("m", "t")] {
            var merged = try run.database(side == "m" ? .mine : .theirs)
            merged.compactPool()
            let entry = try #require(merged.firstEntry(Fixture.id(11)))
            check(entry, side, in: merged)
            check(try #require(entry.history.last), other, in: merged)
            #expect(merged.binaries.count == 2)
        }
    }

    @Test("Unknown elements stay when an app that does not know them saved the file, and both sides' are kept")
    func unknownContent() throws {
        func unknown(_ names: String...) -> UnknownXML {
            var unknown = UnknownXML()
            unknown.elements = names.enumerated().map { index, name in
                UnknownXMLElement(container: "", position: index, fragment: XMLFragment(name: name, attributes: [], content: [.text(name)]))
            }
            return unknown
        }
        var start = Fixture.base()
        try start.rewrite(11) { $0.unknown = unknown("a") }
        start.root.groups[0].unknown = unknown("g")
        start.meta.unknown = unknown("m")
        start.unknown = unknown("r")
        let dropped = try MergeRun(from: start, theirs: { database in
            try database.rewrite(11) { $0.unknown = UnknownXML() }
            try database.retitle(11, "E2", at: 5)
            database.root.groups[0].unknown = UnknownXML()
            (database.meta.unknown, database.unknown) = (UnknownXML(), UnknownXML())
        }).database()
        let entry = try #require(dropped.firstEntry(Fixture.id(11)))
        #expect(Fixture.title(entry) == "E2" && entry.unknown.elements.map(\.fragment.name) == ["a"])
        #expect(dropped.root.groups[0].unknown.elements.map(\.fragment.name) == ["g"])
        #expect(dropped.meta.unknown.elements.map(\.fragment.name) == ["m"] && dropped.unknown.elements.map(\.fragment.name) == ["r"])
        let both = try MergeRun(from: start, mine: { $0.meta.unknown = unknown("m", "n") }, theirs: { $0.meta.unknown = unknown("m", "o") })
        #expect(try both.database().meta.unknown.elements.map(\.fragment.name).sorted() == ["m", "n", "o"])
    }

    @Test("The higher version of the two files is kept", arguments: [(1, 0), (0, 1)])
    func version(mine: Int, theirs: Int) throws {
        let run = try MergeRun(mine: { $0.formatVersion = .init(major: 4, minor: UInt16(mine)) },
                               theirs: { $0.formatVersion = .init(major: 4, minor: UInt16(theirs)) })
        #expect(try run.database().formatVersion == .init(major: 4, minor: 1))
    }
}
