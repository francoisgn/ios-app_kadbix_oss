// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit

/// What the round-trip gate does to a vault in Kadbix (LOT-015): every edit of the public API, on a file KeePass 2.62
/// wrote (Fixtures/keepass-2.62), with fixed UUIDs and times so that two runs give the same content. Synthetic data only.
/// The model parts no public constructor makes yet (an attachment reference, unknown XML) are built through
/// `@testable`, as a file would bring them.
struct RoundTripScenario {
    /// Whether the content uses the KDBX 4.1 features (kdbx_4.1.html): a tagged group, a disabled quality check, a
    /// timed custom data item. Without them a 4.0 file stays 4.0 (KDBX-NOTES G8).
    let uses41: Bool
    private(set) var database: Database
    private var clock = KDBXTimestamp(secondsSinceYearOne: 63_918_000_000)
    private var serial: UInt8 = 0

    static let binName = "Recycle Bin"
    /// 1×1 PNG, the icon of the other fixtures' generators with another pixel.
    static let icon = Array(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGNgYPgPAAEDAQ"
        + "AIicLsAAAAAElFTkSuQmCC") ?? Data())
    /// Every byte value: an attachment read as text anywhere would change.
    static let allBytes = (0...255).map { UInt8($0) }

    static func run(on seed: Database, uses41: Bool) throws -> Database {
        var scenario = Self(uses41: uses41, database: seed)
        try scenario.settings()
        let team = try scenario.groups()
        let rich = try scenario.newEntries(in: team)
        try scenario.editRich(rich)
        try scenario.editSeedEntry()
        try scenario.moves(to: team)
        try scenario.bin(team: team)
        return scenario.database
    }

    // MARK: Helpers

    private mutating func now() -> KDBXTimestamp {
        clock.secondsSinceYearOne += 60
        return clock
    }

    private mutating func fixedUUID() -> UUID {
        serial += 1
        return UUID(uuid: (0x4B, 0x41, 0x44, 0x42, 0x49, 0x58, 0x40, 0x15, 0x80, 0, 0, 0, 0, 0, 0, serial))
    }

    func entry(titled title: String) throws -> Entry {
        var found: Entry?
        Database.forEachGroup(database.root) { group in
            found = found ?? group.entries.first { $0.field("Title")?.value.text == title }
        }
        guard let found else { throw ScenarioError.missing(title) }
        return found
    }

    func group(named name: String) throws -> UUID {
        var found: UUID?
        Database.forEachGroup(database.root) { if $0.name == name { found = $0.uuid } }
        guard let found else { throw ScenarioError.missing(name) }
        return found
    }

    enum ScenarioError: Error { case missing(String) }

    /// A new entry through the editor's draft; its random UUID is then replaced with a fixed one.
    @discardableResult
    private mutating func create(in parent: UUID, _ edit: (inout EntryDraft) -> Void) throws -> UUID {
        var draft = EntryDraft(newEntryIn: parent, of: database)
        edit(&draft)
        try draft.apply(to: &database, now: now())
        guard case .new(_, let random) = draft.target, let created = database.entry(random) else {
            throw ScenarioError.missing("new entry")
        }
        let fixed = fixedUUID()
        replace(random) { $0 = created; $0.uuid = fixed }
        return fixed
    }

    /// Edits an entry through the editor's draft.
    private mutating func edit(_ uuid: UUID, _ change: (inout EntryDraft) -> Void) throws {
        guard var draft = EntryDraft(editing: uuid, in: database) else { throw ScenarioError.missing(uuid.uuidString) }
        change(&draft)
        try draft.apply(to: &database, now: now())
    }

    private mutating func replace(_ uuid: UUID, _ change: (inout Entry) -> Void) {
        func walk(_ group: inout Group) {
            for index in group.entries.indices where group.entries[index].uuid == uuid { change(&group.entries[index]) }
            for index in group.groups.indices { walk(&group.groups[index]) }
        }
        walk(&database.root)
    }

    // MARK: Steps

    private mutating func settings() throws {
        database.meta.databaseName = "Coffre d'été & <tests> 日本 🔐"
        database.meta.databaseNameChanged = now()
        database.meta.databaseDescription = "Two lines\nand a \"quote\""
        database.meta.databaseDescriptionChanged = now()
        database.meta.defaultUserName = "zoé@example.invalid"
        database.meta.defaultUserNameChanged = now()
        database.meta.color = "#3366CC"
        database.meta.settingsChanged = now()
        database.meta.customData.append(CustomDataItem(
            key: "Kadbix.Test", value: "vide ≠ absent", lastModificationTime: uses41 ? now() : nil))
        // The top group: renamed, with notes.
        var root = database.root
        root.name = "Racine"
        root.notes = "Top group notes"
        try database.update(root, now: now())
    }

    private mutating func groups() throws -> UUID {
        var team = Group(name: "Équipe 🚀 & <Ops>")
        team.uuid = fixedUUID()
        team.notes = "First line\nSecond line\twith a tab"
        team.iconID = 12
        team.customData = [CustomDataItem(key: "group.key", value: "group value")]
        var times = Times()
        times.expires = true
        times.expiry = KDBXTimestamp(secondsSinceYearOne: 64_000_000_000)
        team.times = times
        if uses41 { team.tagList = ["ops", "équipe"] }
        try database.add(team, to: database.root.uuid, now: now())
        var empty = Group(name: "Empty group")
        empty.uuid = fixedUUID()
        try database.add(empty, to: team.uuid, now: now())
        return team.uuid
    }

    private mutating func newEntries(in team: UUID) throws -> UUID {
        let rich = try create(in: team) { draft in
            draft.title.text = "Rich entry"
            draft.password.text = " <pass> & \"mot de passe\" 'é' 日本 🔐 \\ end "
            draft.url.text = "https://example.invalid/?a=1&b=<2>#é"
            draft.notes.text = "  leading spaces\r\nWindows line\nUnix line\n\ntrailing newline\n"
            draft.tags = ["web", "été", "two words"]
            draft.expires = true
            draft.expiryTime = KDBXTimestamp(secondsSinceYearOne: 64_100_000_000)
            draft.customFields = [
                .init(key: "Plain field", text: "plain value", isProtected: false),
                .init(key: "Protected field", text: "protected valué", isProtected: true),
                .init(key: "Empty plain", text: "", isProtected: false),
                .init(key: "Empty protected", text: "", isProtected: true),
                .init(key: "Only spaces", text: "   ", isProtected: false),
                .init(key: "Only a newline", text: "\n", isProtected: true),
                .init(key: "Clé <é> & \"k\"", text: "non-ASCII key", isProtected: false),
                .init(key: "Token", text: "upper", isProtected: false),
                .init(key: "token", text: "lower", isProtected: true)
            ]
        }
        try create(in: team) { draft in
            draft.title.text = "One-time codes"
            draft.customFields = [
                .init(key: "otp", text: "otpauth://totp/Ex:zo%C3%A9?secret=GEZDGNBVGY3TQOJQ&period=30&digits=6&issuer=Ex",
                      isProtected: true),
                .init(key: "TimeOtp-Secret-Base32", text: "GEZDGNBVGY3TQOJQ", isProtected: true),
                .init(key: "TimeOtp-Length", text: "8", isProtected: false),
                .init(key: "HmacOtp-Counter", text: "42", isProtected: false),
                .init(key: "TOTP Seed", text: "GEZD GNBV GY3T QOJQ", isProtected: true),
                .init(key: "TOTP Settings", text: "30;6", isProtected: false)
            ]
        }
        // Everything empty: the five standard fields exist with no value.
        try create(in: team) { $0.userName.text = "" }
        return rich
    }

    private mutating func editRich(_ uuid: UUID) throws {
        try edit(uuid) { $0.password.text = "second password" }
        // A content handed out and never attached: the save drops it and renumbers every later one, in history too.
        _ = database.attachmentReference(Array("never attached".utf8), protectInMemory: false)
        // An icon and attachments: `update`, as an app does for what the draft does not edit.
        var entry = try entry(titled: "Rich entry")
        let icon = database.addCustomIcon(Self.icon, now: now())
        let fixedIcon = fixedUUID()
        for index in database.meta.customIcons.indices where database.meta.customIcons[index].uuid == icon {
            database.meta.customIcons[index].uuid = fixedIcon
        }
        entry.customIconUUID = fixedIcon
        entry.iconID = 3
        entry.binaries = [
            EntryBinary(key: "tous les octets é.bin", ref: database.attachmentReference(Self.allBytes, protectInMemory: true)),
            EntryBinary(key: "empty.txt", ref: database.attachmentReference([], protectInMemory: false)),
            EntryBinary(key: "same content.bin", ref: database.attachmentReference(Self.allBytes, protectInMemory: true))
        ]
        try database.update(entry, now: now())
        // One attachment replaced: the old content stays in the history only.
        entry = try self.entry(titled: "Rich entry")
        entry.binaries[1].ref = database.attachmentReference(Array("no longer empty\n".utf8), protectInMemory: false)
        try database.update(entry, now: now())
        try edit(uuid) { draft in
            draft.tags.append("added")
            draft.customFields.removeAll { $0.key == "Plain field" }
            for index in draft.customFields.indices where draft.customFields[index].key == "Protected field" {
                draft.customFields[index].key = "Renamed field"
            }
        }
        try database.removeHistory(of: uuid, at: IndexSet(integer: 0))
    }

    private mutating func editSeedEntry() throws {
        let sample = try entry(titled: "Sample login").uuid
        try edit(sample) { draft in
            draft.password.text = "changed in Kadbix"
            draft.notes.text += "\nEdited."
        }
        var entry = try entry(titled: "Sample login")
        entry.foregroundColor = "#112233"
        entry.backgroundColor = "#FFEEDD"
        entry.overrideURL = "cmd://open {URL}"
        entry.customData = [CustomDataItem(key: "entry.key", value: "entry <value>")]
        entry.qualityCheck = uses41 ? false : nil
        var autoType = AutoType()
        autoType.enabled = false
        autoType.dataTransferObfuscation = 1
        autoType.defaultSequence = "{USERNAME}{TAB}{PASSWORD}{ENTER}"
        autoType.associations = [
            AutoTypeAssociation(window: "Bank é - *", keystrokeSequence: "{PASSWORD}"),
            AutoTypeAssociation(window: "Other window", keystrokeSequence: "")
        ]
        entry.autoType = autoType
        try database.update(entry, now: now())
        try edit(sample) { $0.expires = true; $0.expiryTime = KDBXTimestamp(secondsSinceYearOne: 64_200_000_000) }
    }

    private mutating func moves(to team: UUID) throws {
        try database.move(.entry(entry(titled: "Empty password entry").uuid), to: team, now: now())
        try database.move(.group(group(named: "Nested")), to: team, now: now())
    }

    private mutating func bin(team: UUID) throws {
        let kept = try create(in: team) { $0.title.text = "In the bin" }
        let restored = try create(in: team) { $0.title.text = "Restored" }
        let gone = try create(in: team) { $0.title.text = "Gone" }
        var old = Group(name: "Old group")
        old.uuid = fixedUUID()
        try database.add(old, to: database.root.uuid, now: now())
        try create(in: old.uuid) { $0.title.text = "Gone with its group" }
        // The first delete makes the bin; its random UUID is replaced before anything refers to it.
        try database.deleteEntry(gone, recycleBinName: Self.binName, now: now())
        if let random = database.meta.recycleBinUUID, let index = database.root.groups.firstIndex(where: { $0.uuid == random }) {
            let fixed = fixedUUID()
            database.root.groups[index].uuid = fixed
            database.meta.recycleBinUUID = fixed
        }
        try database.deleteGroup(old.uuid, recycleBinName: Self.binName, now: now())
        database.emptyRecycleBin(now: now())
        try database.deleteEntry(restored, recycleBinName: Self.binName, now: now())
        try database.restore(.entry(restored), now: now())
        try database.deleteEntry(kept, recycleBinName: Self.binName, now: now())
    }
}
