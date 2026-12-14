// SPDX-License-Identifier: MPL-2.0
import Foundation

// The XML model of a KeePass database, element by element as the official XML schema declares it
// (https://keepass.info/help/download/KDBX_XML.xsd, "KDBX 4.1 XML Schema", docs/specs/README.md §1.4 and §3).
// Value types, built once by `DatabaseXMLReader`; the writer is LOT-013. What this model does not know is kept in
// `UnknownXML` beside the nearest modelled element (KDBX-NOTES G4), so a writer can put it back.
// An optional `Bool` is an XSD `TBool` element that may be absent: absent and "False" are kept apart for the writer.
// swiftlint:disable discouraged_optional_boolean

/// A decrypted KeePass database: the `KeePassFile` document of a KDBX file and its binary pool.
public struct Database: Sendable {
    /// The format version of the file it was read from (outer header).
    public var formatVersion: FormatVersion
    /// `KeePassFile/Meta`.
    public var meta: Meta
    /// `KeePassFile/Root/Group`: the root group.
    public var root: Group
    /// `KeePassFile/Root/DeletedObjects`, in document order.
    public var deletedObjects: [DeletedObject]
    /// The binary pool that `Entry.binaries` refer to by index: KDBX 4 inner header field 3 in file order; KDBX 3.1
    /// `Meta/Binaries/Binary`, at the position its `ID` attribute gives.
    /// Append-only for callers (`attachmentReference`): removing or reordering shifts the indices references and
    /// `releasedBinaries` hold; only a save drops a binary, in its own copy (KDBX-NOTES G6).
    public var binaries: [InnerBinary]
    /// Unknown content of `KeePassFile` (container "") and of `Root` (container "Root").
    public var unknown: UnknownXML
    /// The outer settings `KDBXDatabase.save` uses: the file's own when opened; nil when its cipher is not one this
    /// library writes.
    public var saveSettings: KDBXSaveSettings?
    /// Pool indices that edits released (LOT-014): a save drops each one nothing refers to then, in its own copy
    /// (`compactPool`, KDBX-NOTES G6). Not persisted. Indices stay stable in memory, so a reference a caller still holds
    /// (a copy read before an edit, an `attachmentReference` result) keeps naming the same binary. Appended ones too.
    var releasedBinaries: Set<Int> = []

    /// The pool binary an entry's reference points to; nil for a dangling reference, which is kept as read.
    public func binary(_ reference: EntryBinary) -> InnerBinary? {
        binaries.indices.contains(reference.ref) ? binaries[reference.ref] : nil
    }
}

/// Seconds since 0001-01-01 00:00:00 UTC, the KDBX 4 time unit (XSD `TDateTime`, kdbx_4.html): kept as the integer the
/// file stores, so a writer gives back the same value.
public struct KDBXTimestamp: Hashable, Comparable, Sendable {
    /// Seconds from 0001-01-01 00:00:00 UTC (proleptic Gregorian calendar) to 2001-01-01, Foundation's reference date:
    /// 730 485 days (derived/KEEFORGE-132966f.md G1.7, checked with Python's `datetime` in xml-model.json).
    static let secondsToReferenceDate: Int64 = 63_113_904_000

    /// The stored count of seconds since 0001-01-01 00:00:00 UTC.
    public var secondsSinceYearOne: Int64

    /// A timestamp from its stored count of seconds.
    public init(secondsSinceYearOne: Int64) {
        self.secondsSinceYearOne = secondsSinceYearOne
    }

    /// The same instant as a `Date`.
    public var date: Date {
        Date(timeIntervalSinceReferenceDate: TimeInterval(secondsSinceYearOne - Self.secondsToReferenceDate))
    }

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.secondsSinceYearOne < rhs.secondsSinceYearOne }
}

/// XSD `TNullableBoolEx` (`Group/EnableAutoType`, `Group/EnableSearching`): "null" inherits from the parent group.
public enum InheritableSetting: Sendable, Hashable {
    /// "null": as the parent group.
    case inherit
    /// "true".
    case enabled
    /// "false".
    case disabled
}

/// `KeePassFile/Meta` (XSD `TMeta`). A missing element is nil (or empty for text); an empty element counts as missing.
public struct Meta: Sendable {
    /// `Generator`: the application that wrote the document.
    public var generator = ""
    /// `HeaderHash`: KDBX 3.1 only, checked against the outer header when the file is read (lesson K8).
    public var headerHash: [UInt8]?
    /// `SettingsChanged`.
    public var settingsChanged: KDBXTimestamp?
    /// `DatabaseName`.
    public var databaseName = ""
    /// `DatabaseNameChanged`.
    public var databaseNameChanged: KDBXTimestamp?
    /// `DatabaseDescription`.
    public var databaseDescription = ""
    /// `DatabaseDescriptionChanged`.
    public var databaseDescriptionChanged: KDBXTimestamp?
    /// `DefaultUserName`: user name for new entries.
    public var defaultUserName = ""
    /// `DefaultUserNameChanged`.
    public var defaultUserNameChanged: KDBXTimestamp?
    /// `MaintenanceHistoryDays`.
    public var maintenanceHistoryDays: UInt32?
    /// `Color`: "#RRGGBB" or empty, as stored.
    public var color = ""
    /// `MasterKeyChanged`.
    public var masterKeyChanged: KDBXTimestamp? // swiftlint:disable:this inclusive_language
    /// `MasterKeyChangeRec`: days until a change is recommended, -1 never.
    public var masterKeyChangeRecommended: Int64? // swiftlint:disable:this inclusive_language
    /// `MasterKeyChangeForce`: days until a change is enforced, -1 never.
    public var masterKeyChangeForced: Int64? // swiftlint:disable:this inclusive_language
    /// `MasterKeyChangeForceOnce`.
    public var masterKeyChangeForceOnce: Bool? // swiftlint:disable:this inclusive_language
    /// `MemoryProtection`.
    public var memoryProtection: MemoryProtection?
    /// `CustomIcons/Icon`, in document order.
    public var customIcons: [CustomIcon] = []
    /// `RecycleBinEnabled`.
    public var recycleBinEnabled: Bool?
    /// `RecycleBinUUID`: the zero UUID means none yet.
    public var recycleBinUUID: UUID?
    /// `RecycleBinChanged`.
    public var recycleBinChanged: KDBXTimestamp?
    /// `EntryTemplatesGroup`.
    public var entryTemplatesGroup: UUID?
    /// `EntryTemplatesGroupChanged`.
    public var entryTemplatesGroupChanged: KDBXTimestamp?
    /// `HistoryMaxItems`: -1 unlimited.
    public var historyMaxItems: Int32?
    /// `HistoryMaxSize`: bytes, -1 unlimited.
    public var historyMaxSize: Int64?
    /// `LastSelectedGroup`.
    public var lastSelectedGroup: UUID?
    /// `LastTopVisibleGroup`.
    public var lastTopVisibleGroup: UUID?
    /// `CustomData/Item`, in document order (4.1: each item may carry `LastModificationTime`).
    public var customData: [CustomDataItem] = []
    /// Unknown content of `Meta` and of its lists (containers "CustomIcons", "CustomData", "Binaries").
    public var unknown = UnknownXML()
}

/// `Meta/MemoryProtection` (XSD `TMemoryProtectionConfig`): which standard fields new values protect.
public struct MemoryProtection: Sendable {
    /// `ProtectTitle`.
    public var protectTitle: Bool?
    /// `ProtectUserName`.
    public var protectUserName: Bool?
    /// `ProtectPassword`.
    public var protectPassword: Bool?
    /// `ProtectURL`.
    public var protectURL: Bool?
    /// `ProtectNotes`.
    public var protectNotes: Bool?
    /// Unknown content of `MemoryProtection`.
    public var unknown = UnknownXML()
}

/// `Meta/CustomIcons/Icon` (XSD `TCustomIcon`).
public struct CustomIcon: Sendable {
    /// `UUID`, the key `CustomIconUUID` refers to.
    public var uuid: UUID
    /// `Data`: the image bytes (Base64 in the XML).
    public var data: [UInt8]
    /// `Name` (4.1).
    public var name: String?
    /// `LastModificationTime` (4.1).
    public var lastModificationTime: KDBXTimestamp?
    /// Unknown content of `Icon`.
    public var unknown = UnknownXML()
}

/// A `CustomData/Item` (XSD `TCustomData`, `TCustomDataWithTimes`): plugin data, not protected in memory.
public struct CustomDataItem: Sendable {
    /// `Key`.
    public var key: String
    /// `Value`.
    public var value: String
    /// `LastModificationTime` (4.1, `Meta/CustomData` only).
    public var lastModificationTime: KDBXTimestamp?
    /// Unknown content of `Item`.
    public var unknown = UnknownXML()
}

/// `Times` of a group or an entry (XSD `TTimes`).
public struct Times: Sendable {
    /// `CreationTime`.
    public var creation: KDBXTimestamp?
    /// `LastModificationTime`.
    public var lastModification: KDBXTimestamp?
    /// `LastAccessTime`.
    public var lastAccess: KDBXTimestamp?
    /// `ExpiryTime`.
    public var expiry: KDBXTimestamp?
    /// `Expires`.
    public var expires: Bool?
    /// `UsageCount`.
    public var usageCount: UInt64?
    /// `LocationChanged`.
    public var locationChanged: KDBXTimestamp?
    /// Unknown content of `Times`.
    public var unknown = UnknownXML()
}

/// A group (XSD `TGroup`).
public struct Group: Sendable {
    /// `UUID`.
    public var uuid: UUID
    /// `Name`.
    public var name = ""
    /// `Notes`.
    public var notes = ""
    /// `IconID`.
    public var iconID: Int32?
    /// `CustomIconUUID`: overrides `iconID` when not zero.
    public var customIconUUID: UUID?
    /// `Times`.
    public var times: Times?
    /// `IsExpanded`.
    public var isExpanded: Bool?
    /// `DefaultAutoTypeSequence`.
    public var defaultAutoTypeSequence = ""
    /// `EnableAutoType`.
    public var enableAutoType: InheritableSetting?
    /// `EnableSearching`.
    public var enableSearching: InheritableSetting?
    /// `LastTopVisibleEntry`.
    public var lastTopVisibleEntry: UUID?
    /// `PreviousParentGroup` (4.1).
    public var previousParentGroup: UUID?
    /// `Tags` (4.1), as stored: ';'-separated per the XSD; KeePassXC 2.7.6 writes ',' (tags set as `web;sample`,
    /// Tests/KDBXKitTests/Fixtures/keepassxc-2.7.6/password.expected.xml:63 and MANIFEST.md); see `tagList`.
    public var tags = ""
    /// `CustomData/Item`, in document order.
    public var customData: [CustomDataItem] = []
    /// `Entry` children, in document order.
    public var entries: [Entry] = []
    /// `Group` children, in document order.
    public var groups: [Group] = []
    /// Unknown content of `Group` and of its `CustomData` (container "CustomData").
    public var unknown = UnknownXML()

    /// `tags` split on ';' and ',' (the two separators writers use), empty items dropped; set: stored ';'-separated.
    public var tagList: [String] {
        get { TagList.split(tags) }
        set { tags = TagList.join(newValue) }
    }
}

/// An entry or a history item (XSD `TEntry`).
public struct Entry: Sendable {
    /// `UUID`: a history item has the UUID of its entry (XSD comment on `KUuid`).
    public var uuid: UUID
    /// `IconID`.
    public var iconID: Int32?
    /// `CustomIconUUID`.
    public var customIconUUID: UUID?
    /// `ForegroundColor`, as stored.
    public var foregroundColor = ""
    /// `BackgroundColor`, as stored.
    public var backgroundColor = ""
    /// `OverrideURL`.
    public var overrideURL = ""
    /// `QualityCheck` (4.1; absent means on).
    public var qualityCheck: Bool?
    /// `Tags`, as stored; see `tagList`.
    public var tags = ""
    /// `PreviousParentGroup` (4.1).
    public var previousParentGroup: UUID?
    /// `Times`.
    public var times: Times?
    /// `String` children, in document order (standard keys Title, UserName, Password, URL, Notes, and custom ones such
    /// as `otp` or `TimeOtp-*`, kept byte for byte: lesson K4).
    public var fields: [EntryField] = []
    /// `Binary` children: references into `Database.binaries`.
    public var binaries: [EntryBinary] = []
    /// `AutoType`.
    public var autoType: AutoType?
    /// `CustomData/Item`, in document order.
    public var customData: [CustomDataItem] = []
    /// `History/Entry`, in document order.
    public var history: [Entry] = []
    /// Unknown content of `Entry` and of its lists (containers "CustomData", "History").
    public var unknown = UnknownXML()

    /// The first field with this key (keys are case-sensitive).
    public func field(_ key: String) -> EntryField? {
        fields.first { $0.key == key }
    }

    /// `tags` split on ';' and ','; set: stored ';'-separated.
    public var tagList: [String] {
        get { TagList.split(tags) }
        set { tags = TagList.join(newValue) }
    }
}

/// A `String` of an entry (XSD `TProtectedString`).
public struct EntryField: Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    /// `Key`.
    public var key: String
    /// `Value`.
    public var value: EntryValue
    /// Unknown content of `String` (attributes of `Key` and `Value` under their names).
    public var unknown = UnknownXML()

    /// The key and a redacted value: the value may be a password (AGENTS.md §3.8).
    public var description: String { "EntryField(" + key + ": " + value.description + ")" }
    /// Same as `description`.
    public var debugDescription: String { description }
    /// Only the key, so `dump` and debuggers that use the mirror do not show the value.
    public var customMirror: Mirror { Mirror(self, children: ["key": key], displayStyle: .struct) }
}

/// The value of an entry field.
public enum EntryValue: Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    /// Stored in clear (no `Protected` attribute, or "False").
    case plain(String)
    /// `Protected="True"` (inner stream, unmasked in document order) or `ProtectInMemory="True"` (plain XML): the UTF-8
    /// plaintext in wipeable storage (AGENTS.md §3.8).
    case protected(SecretBytes)

    /// Never the value: plain values can be secrets too (custom fields, TOTP seeds).
    public var description: String {
        switch self {
        case .plain(let text): "plain(" + String(text.utf8.count) + " bytes)"
        case .protected(let secret): "protected(" + String(secret.bytes.count) + " bytes)"
        }
    }
    /// Same as `description`.
    public var debugDescription: String { description }
    /// No children, so `dump` and debuggers that use the mirror do not show the value.
    public var customMirror: Mirror { Mirror(self, children: [], displayStyle: .enum) }

    /// True when the file protects the value.
    public var isProtected: Bool {
        if case .protected = self { return true }
        return false
    }

    /// The value as text; nil when protected bytes are not UTF-8. A protected value's text is a copy: not wiped.
    public var text: String? {
        switch self {
        case .plain(let text): text
        case .protected(let secret): String(bytes: secret.bytes, encoding: .utf8)
        }
    }
}

/// A `Binary` of an entry (XSD `TProtectedBinary`): a name and a reference into the pool.
public struct EntryBinary: Sendable {
    /// `Key`: the attachment's file name.
    public var key: String
    /// `Value/@Ref`: index in `Database.binaries`.
    public var ref: Int
    /// Unknown content of `Binary`.
    public var unknown = UnknownXML()
}

/// `Entry/AutoType` (XSD `TAutoType`).
public struct AutoType: Sendable {
    /// `Enabled`.
    public var enabled: Bool?
    /// `DataTransferObfuscation`: 0 none, 1 two-channel.
    public var dataTransferObfuscation: Int32?
    /// `DefaultSequence`.
    public var defaultSequence = ""
    /// `Association`, in document order.
    public var associations: [AutoTypeAssociation] = []
    /// Unknown content of `AutoType`.
    public var unknown = UnknownXML()
}

/// `AutoType/Association`.
public struct AutoTypeAssociation: Sendable {
    /// `Window`.
    public var window = ""
    /// `KeystrokeSequence`.
    public var keystrokeSequence = ""
    /// Unknown content of `Association`.
    public var unknown = UnknownXML()
}

/// `Root/DeletedObjects/DeletedObject` (XSD `TDeletedObjects`).
public struct DeletedObject: Sendable {
    /// `UUID` of the deleted object.
    public var uuid: UUID
    /// `DeletionTime`.
    public var deletionTime: KDBXTimestamp?
    /// Unknown content of `DeletedObject`.
    public var unknown = UnknownXML()
}

/// Splits a stored tag string.
enum TagList {
    static func split(_ tags: String) -> [String] {
        tags.split(whereSeparator: { $0 == ";" || $0 == "," })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// Tags joined with ';', the XSD's separator: each item split again, trimmed, empty items and repeats dropped.
    static func join(_ tags: [String]) -> String {
        var seen = Set<String>()
        return tags.flatMap(split).filter { seen.insert($0).inserted }.joined(separator: ";")
    }
}
// swiftlint:enable discouraged_optional_boolean
