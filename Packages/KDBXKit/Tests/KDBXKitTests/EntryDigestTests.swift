// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit
import Testing

/// The canonical entry digest (#240, #185 §5): equal after a save and re-read, different when any covered family
/// changes, canonical over order and pool position, with and without UUID; the flat variant for CSV and text sources.
@Suite("Canonical entry digest")
struct EntryDigestTests {
    static let now = DatabaseEditTests.now

    /// A database holding one entry with every family filled, two pool binaries and one custom icon.
    static func database() throws -> (database: Database, entry: UUID) {
        let fixture = try DatabaseImportTests.source()
        return (fixture.database, fixture.top)
    }

    static func digest(_ database: Database, _ uuid: UUID, includingUUID: Bool = true) throws -> EntryDigest {
        database.digest(of: try #require(database.firstEntry(uuid)), includingUUID: includingUUID)
    }

    @Test("The digest is equal after a save and a re-read, history and attachments included")
    func roundTrip() throws {
        let (database, uuid) = try Self.database()
        let key = try KDBXSaveTests.key()
        let reread = try KDBXDatabase.open(KDBXDatabase.save(database, key: key, options: .tests()), key: key, options: .tests())
        let before = try Self.digest(database, uuid)
        #expect(before.bytes.count == 32)
        #expect(Set(before.families.keys) == Set(EntryDigestFamily.allCases))
        #expect(try Self.digest(reread, uuid) == before)
    }

    @Test("A change in one family changes that family's digest and the whole digest, and no other family",
          arguments: EntryDigestFamily.allCases)
    func familyChange(family: EntryDigestFamily) throws {
        let (database, uuid) = try Self.database()
        let before = try Self.digest(database, uuid)
        var entry = try #require(database.firstEntry(uuid))
        switch family {
        case .uuid: entry.uuid = UUID()
        case .strings: entry.fields[1].value = .secret("changed")
        case .attachments: entry.binaries[0].ref = 1
        case .history: entry.history[0].fields[0].value = .plain("old title, changed")
        case .icon: entry.customIconUUID = nil
        case .tags: entry.tags = "x;z"
        case .times: entry.times?.expires = true
        case .autoType: entry.autoType?.associations[0].window = "Other window"
        case .customData: entry.customData[0].value = "changed"
        case .properties: entry.foregroundColor = "#00FF00"
        }
        let after = database.digest(of: entry)
        #expect(after.differences(from: before) == [family])
        #expect(after.bytes != before.bytes)
    }

    @Test("Without UUID, an entry and its history with new UUIDs keep their digest; with UUID, only .uuid differs")
    func withoutUUID() throws {
        let (database, uuid) = try Self.database()
        var entry = try #require(database.firstEntry(uuid))
        let original = entry
        let fresh = UUID()
        entry.uuid = fresh
        for index in entry.history.indices { entry.history[index].uuid = fresh }
        #expect(database.digest(of: entry, includingUUID: false) == database.digest(of: original, includingUUID: false))
        #expect(database.digest(of: entry, includingUUID: false).families[.uuid] == nil)
        #expect(database.digest(of: entry).differences(from: database.digest(of: original)) == [.uuid, .history])
    }

    @Test("Canonical: field, attachment, tag and custom data order, pool position and custom icon UUID do not count")
    func canonical() throws {
        var (database, uuid) = try Self.database()
        let before = try Self.digest(database, uuid)
        var entry = try #require(database.firstEntry(uuid))
        entry.fields.reverse()
        entry.binaries.reverse()
        entry.tags = "y,x"
        entry.customData.reverse()
        // The same content at another pool index, and the same image under another icon UUID.
        let original = entry.binaries[1].ref
        database.binaries.append(database.binaries[original])
        entry.binaries[1].ref = database.binaries.count - 1
        let icon = try #require(database.meta.customIcons.first { $0.uuid == entry.customIconUUID })
        let copy = UUID()
        database.meta.customIcons.append(CustomIcon(uuid: copy, data: icon.data))
        entry.customIconUUID = copy
        #expect(database.digest(of: entry) == before)
    }

    @Test("A protection flag change counts in the strings and attachments families")
    func protectionCounts() throws {
        let (database, uuid) = try Self.database()
        var entry = try #require(database.firstEntry(uuid))
        let before = database.digest(of: entry)
        let password = try #require(entry.fields.firstIndex { $0.key == "Password" })
        entry.fields[password].value = .plain(entry.fields[password].value.text ?? "")
        #expect(database.digest(of: entry).differences(from: before) == [.strings])
    }

    @Test("A dangling attachment or custom icon reference has its own digest, apart from a resolved one")
    func dangling() throws {
        let (database, uuid) = try Self.database()
        var entry = try #require(database.firstEntry(uuid))
        let before = database.digest(of: entry)
        entry.binaries[0].ref = 99
        entry.customIconUUID = UUID()
        #expect(database.digest(of: entry).differences(from: before) == [.attachments, .icon])
    }

    @Test("Flat digest: sorted (key, value) pairs, protection ignored, other keys left out with `keys`")
    func flat() {
        let record = [EntryField(key: "Title", value: .plain("t")), EntryField(key: "Password", value: .plain("p"))]
        let entry = [EntryField(key: "Password", value: .secret("p")), EntryField(key: "Title", value: .plain("t")),
                     EntryField(key: "Extra", value: .plain("e"))]
        let keys = Set(record.map(\.key))
        #expect(Database.flatDigest(of: record).count == 32)
        #expect(Database.flatDigest(of: entry, keys: keys) == Database.flatDigest(of: record))
        #expect(Database.flatDigest(of: entry) != Database.flatDigest(of: record))
        var changed = entry
        changed[1].value = .plain("T")
        #expect(Database.flatDigest(of: changed, keys: keys) != Database.flatDigest(of: record))
        // A key boundary cannot move: ("ab", "c") is not ("a", "bc").
        #expect(Database.flatDigest(of: [EntryField(key: "ab", value: .plain("c"))])
                != Database.flatDigest(of: [EntryField(key: "a", value: .plain("bc"))]))
    }
}
