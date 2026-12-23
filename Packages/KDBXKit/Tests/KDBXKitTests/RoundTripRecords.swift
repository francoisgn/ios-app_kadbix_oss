// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit

/// A database as flat records (path → value), the neutral form of the round-trip gate (LOT-015,
/// docs/lots/LOT-015-round-trip.md). `Fixtures/roundtrip/records.py` makes the same records from the XML export of
/// KeePassXC or KeePass, without KDBXKit: two readers written apart, compared key by key.
///
/// - Path: `meta/<Element>`, `group/<uuid>/<Element>`, `entry/<uuid>/<Element>`, history items as
///   `entry/<uuid>/history/<index>/<Element>`. UUIDs are 32 hexadecimal digits.
/// - An absent element and an empty one give no record (the reader takes them as equal), except a field, an
///   attachment and a custom data item, whose existence counts: their value may be empty.
/// - A field is `protected:<text>` or `plain:<text>`; an attachment is `<size>:<SHA-256>`; a time is its seconds.
/// - `…/BinaryFlag/<name>` is the memory protection flag of an attachment, `…/order/<list>` the keys of a list in file
///   order, repeats included.
/// - Keys in paths are written in ASCII (`escaped`): two that differ only by Unicode normalisation stay two.
/// - `pool/…` is each attachment content no entry refers to (KDBX-NOTES G6).
/// - Unknown content is `…/unknown/<container>/<n>` (KDBX-NOTES G4).
/// - `file/…` is what the outer and inner headers say; no XML export has it.
struct RoundTripRecords {
    private(set) var records: [String: String] = [:]
    private let database: Database

    static func of(_ database: Database) -> [String: String] {
        var builder = Self(database: database)
        builder.meta(database.meta)
        builder.group(database.root)
        for (index, object) in database.deletedObjects.enumerated() {
            builder.put("deleted/\(index)", hex(object.uuid) + "@" + (seconds(object.deletionTime) ?? ""))
            builder.unknown(object.unknown, at: "deleted/\(index)")
        }
        builder.unknown(database.unknown, at: "document")
        builder.file()
        builder.unreferencedBinaries()
        return builder.records
    }

    private init(database: Database) {
        self.database = database
    }

    static func hex(_ uuid: UUID) -> String { uuid.uuidString.replacingOccurrences(of: "-", with: "") }

    private static func seconds(_ time: KDBXTimestamp?) -> String? { time.map { String($0.secondsSinceYearOne) } }

    private static func digest(_ bytes: [UInt8]) -> String {
        "\(bytes.count):" + PlatformCrypto.sha256(bytes).map { String(format: "%02x", $0) }.joined()
    }

    private mutating func put(_ path: String, _ value: String?) {
        guard let value, !value.isEmpty else { return }
        records[path] = value
    }

    private mutating func put(_ path: String, _ value: Bool?) { // swiftlint:disable:this discouraged_optional_boolean
        put(path, value.map { $0 ? "true" : "false" })
    }

    private mutating func put(_ path: String, _ value: UUID?) { put(path, value.map(Self.hex)) }

    private mutating func put(_ path: String, _ value: KDBXTimestamp?) { put(path, Self.seconds(value)) }

    private mutating func put(_ path: String, _ value: InheritableSetting?) {
        put(path, value.map { setting in
            switch setting {
            case .inherit: "null"
            case .enabled: "true"
            case .disabled: "false"
            }
        })
    }

    /// `key` as a part of a path: anything but printable ASCII as `\u{…}`, as `records.py` writes it.
    static func escaped(_ key: String) -> String {
        key.unicodeScalars.map { (0x20...0x7E).contains($0.value) ? String($0) : "\\u{" + String($0.value, radix: 16) + "}" }.joined()
    }

    private mutating func order(_ keys: [String], of list: String, at path: String) {
        put(path + "/order/" + list, keys.map(Self.escaped).joined(separator: " | "))
    }

    /// What an edit released is left out: a save drops it (`compactPool`).
    private mutating func unreferencedBinaries() {
        var used = Set<Int>()
        Database.forEachGroup(database.root) { used.formUnion(Database.binaryRefs($0.entries)) }
        for (index, binary) in database.binaries.enumerated() where !used.contains(index) && !database.releasedBinaries.contains(index) {
            records["pool/" + Self.digest(binary.content)] = String(binary.flags)
        }
    }

    private mutating func file() {
        put("file/Version", database.formatVersion.description)
        guard let settings = database.saveSettings else { return }
        put("file/Cipher", "\(settings.cipher)")
        put("file/Compression", "\(settings.compression)")
        // The seed or salt changes at every save.
        for item in settings.kdfParameters.items where item.key != "S" { put("file/KDF/" + item.key, "\(item.value)") }
        for item in settings.publicCustomData?.items ?? [] { put("file/PublicCustomData/" + item.key, "\(item.value)") }
        for field in settings.unknownOuterFields { put("file/OuterField/\(field.id)", "\(field.value)") }
        for field in settings.unknownInnerFields { put("file/InnerField/\(field.id)", "\(field.value)") }
    }

    private mutating func meta(_ meta: Meta) {
        put("meta/Generator", meta.generator)
        put("meta/SettingsChanged", meta.settingsChanged)
        put("meta/DatabaseName", meta.databaseName)
        put("meta/DatabaseNameChanged", meta.databaseNameChanged)
        put("meta/DatabaseDescription", meta.databaseDescription)
        put("meta/DatabaseDescriptionChanged", meta.databaseDescriptionChanged)
        put("meta/DefaultUserName", meta.defaultUserName)
        put("meta/DefaultUserNameChanged", meta.defaultUserNameChanged)
        put("meta/MaintenanceHistoryDays", meta.maintenanceHistoryDays.map { String($0) })
        put("meta/Color", meta.color)
        put("meta/MasterKeyChanged", meta.masterKeyChanged)
        put("meta/MasterKeyChangeRec", meta.masterKeyChangeRecommended.map { String($0) })
        put("meta/MasterKeyChangeForce", meta.masterKeyChangeForced.map { String($0) })
        put("meta/MasterKeyChangeForceOnce", meta.masterKeyChangeForceOnce)
        put("meta/ProtectTitle", meta.memoryProtection?.protectTitle)
        put("meta/ProtectUserName", meta.memoryProtection?.protectUserName)
        put("meta/ProtectPassword", meta.memoryProtection?.protectPassword)
        put("meta/ProtectURL", meta.memoryProtection?.protectURL)
        put("meta/ProtectNotes", meta.memoryProtection?.protectNotes)
        if let protection = meta.memoryProtection { unknown(protection.unknown, at: "meta/MemoryProtection") }
        put("meta/RecycleBinEnabled", meta.recycleBinEnabled)
        put("meta/RecycleBinUUID", meta.recycleBinUUID)
        put("meta/RecycleBinChanged", meta.recycleBinChanged)
        put("meta/EntryTemplatesGroup", meta.entryTemplatesGroup)
        put("meta/EntryTemplatesGroupChanged", meta.entryTemplatesGroupChanged)
        put("meta/HistoryMaxItems", meta.historyMaxItems.map { String($0) })
        put("meta/HistoryMaxSize", meta.historyMaxSize.map { String($0) })
        put("meta/LastSelectedGroup", meta.lastSelectedGroup)
        put("meta/LastTopVisibleGroup", meta.lastTopVisibleGroup)
        for icon in meta.customIcons {
            let path = "icon/" + Self.hex(icon.uuid)
            put(path + "/Data", Self.digest(icon.data))
            put(path + "/Name", icon.name)
            put(path + "/LastModificationTime", icon.lastModificationTime)
            unknown(icon.unknown, at: path)
        }
        customData(meta.customData, at: "meta")
        unknown(meta.unknown, at: "meta")
    }

    private mutating func times(_ times: Times?, at path: String) {
        guard let times else { return }
        put(path + "/CreationTime", times.creation)
        put(path + "/LastModificationTime", times.lastModification)
        put(path + "/LastAccessTime", times.lastAccess)
        put(path + "/ExpiryTime", times.expiry)
        put(path + "/Expires", times.expires)
        put(path + "/UsageCount", times.usageCount.map { String($0) })
        put(path + "/LocationChanged", times.locationChanged)
        unknown(times.unknown, at: path + "/Times")
    }

    private mutating func customData(_ items: [CustomDataItem], at path: String) {
        for item in items {
            let key = Self.escaped(item.key)
            records[path + "/CustomData/" + key] = item.value
            put(path + "/CustomDataTime/" + key, item.lastModificationTime)
            unknown(item.unknown, at: path + "/CustomData/" + key)
        }
        order(items.map(\.key), of: "CustomData", at: path)
    }

    private mutating func group(_ group: Group) {
        let path = "group/" + Self.hex(group.uuid)
        put(path + "/Name", group.name)
        put(path + "/Notes", group.notes)
        put(path + "/IconID", group.iconID.map { String($0) })
        put(path + "/CustomIconUUID", group.customIconUUID)
        times(group.times, at: path)
        put(path + "/IsExpanded", group.isExpanded)
        put(path + "/DefaultAutoTypeSequence", group.defaultAutoTypeSequence)
        put(path + "/EnableAutoType", group.enableAutoType)
        put(path + "/EnableSearching", group.enableSearching)
        put(path + "/LastTopVisibleEntry", group.lastTopVisibleEntry)
        put(path + "/PreviousParentGroup", group.previousParentGroup)
        put(path + "/Tags", group.tagList.sorted().joined(separator: ";"))
        customData(group.customData, at: path)
        put(path + "/entries", group.entries.map { Self.hex($0.uuid) }.joined(separator: ","))
        put(path + "/groups", group.groups.map { Self.hex($0.uuid) }.joined(separator: ","))
        unknown(group.unknown, at: path)
        for entry in group.entries { self.entry(entry, at: "entry/" + Self.hex(entry.uuid)) }
        for child in group.groups { self.group(child) }
    }

    private mutating func entry(_ entry: Entry, at path: String) {
        put(path + "/UUID", entry.uuid)
        put(path + "/IconID", entry.iconID.map { String($0) })
        put(path + "/CustomIconUUID", entry.customIconUUID)
        put(path + "/ForegroundColor", entry.foregroundColor)
        put(path + "/BackgroundColor", entry.backgroundColor)
        put(path + "/OverrideURL", entry.overrideURL)
        put(path + "/QualityCheck", entry.qualityCheck)
        put(path + "/Tags", entry.tagList.sorted().joined(separator: ";"))
        put(path + "/PreviousParentGroup", entry.previousParentGroup)
        times(entry.times, at: path)
        for field in entry.fields {
            let kind = field.value.isProtected ? "protected:" : "plain:"
            let fieldPath = path + "/String/" + Self.escaped(field.key)
            records[fieldPath] = kind + (field.value.text ?? "<not text>")
            unknown(field.unknown, at: fieldPath)
        }
        order(entry.fields.map(\.key), of: "String", at: path)
        for reference in entry.binaries {
            let key = Self.escaped(reference.key)
            let binary = database.binary(reference)
            records[path + "/Binary/" + key] = binary.map { Self.digest($0.content) } ?? "<dangling>"
            put(path + "/BinaryFlag/" + key, binary.map { String($0.flags) })
            unknown(reference.unknown, at: path + "/Binary/" + key)
        }
        order(entry.binaries.map(\.key), of: "Binary", at: path)
        if let autoType = entry.autoType {
            put(path + "/AutoTypeEnabled", autoType.enabled)
            put(path + "/DataTransferObfuscation", autoType.dataTransferObfuscation.map { String($0) })
            put(path + "/DefaultSequence", autoType.defaultSequence)
            for (index, association) in autoType.associations.enumerated() {
                records[path + "/Association/\(index)"] = association.window + " -> " + association.keystrokeSequence
                unknown(association.unknown, at: path + "/Association/\(index)")
            }
            unknown(autoType.unknown, at: path + "/AutoType")
        }
        customData(entry.customData, at: path)
        unknown(entry.unknown, at: path)
        put(path + "/historyCount", String(entry.history.count))
        for (index, item) in entry.history.enumerated() { self.entry(item, at: path + "/history/\(index)") }
    }

    private mutating func unknown(_ unknown: UnknownXML, at path: String) {
        for (index, element) in unknown.elements.enumerated() {
            records[path + "/unknown/" + element.container + "/\(index)"] = ModelDump.text(of: element.fragment)
        }
        for attribute in unknown.attributes {
            records[path + "/unknown/" + attribute.element + "@" + attribute.name] = attribute.value
        }
    }
}
