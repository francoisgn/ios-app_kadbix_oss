// SPDX-License-Identifier: MPL-2.0
import Foundation

// The engine side of the entry editor (LOT-040 part 1, docs/lots/LOT-040-edit-screens.md). An edit screen works on a
// draft of plain values; the draft checks itself, then writes through the LOT-014 edits (`Database.update`, which keeps
// the history and applies its limits, or `Database.add`). Sources:
// - XSD `TEntry/String` (`TProtectedString`) and `GProtectedData` (https://keepass.info/help/download/KDBX_XML.xsd):
//   standard keys Title, UserName, Password, URL, Notes (docs/specs/README.md §1.4), protection per value;
// - KeePass entry help (https://keepass.info/help/v2/entry.html): a custom string field's "name must be unique (within
//   the entry)"; tags separated by commas or semicolons;
// - XSD `TMemoryProtectionConfig` and `Meta/DefaultUserName` for new values; the default when absent: KDBX-NOTES G26;
// - XSD `TTimes/LastAccessTime`: "an access is not considered to be a database change", so an edit leaves it.

/// A standard string field of an entry (XSD `TEntry/String`, docs/specs/README.md §1.4).
public enum StandardField: String, CaseIterable, Sendable {
    /// `Title`.
    case title = "Title"
    /// `UserName`.
    case userName = "UserName"
    /// `Password`.
    case password = "Password"
    /// `URL`.
    case url = "URL"
    /// `Notes`.
    case notes = "Notes"

    /// The five keys, in the order a new entry stores them.
    static let keys = Set(allCases.map(\.rawValue))
}

/// One field of an `EntryDraft` that fails `validate()`.
public enum EntryDraftFieldRef: Equatable, Sendable {
    /// A standard field.
    case standard(StandardField)
    /// A custom field, by its draft id.
    case custom(UUID)
}

/// Why a draft cannot be applied as it is; the app shows it next to the field.
public enum EntryDraftIssue: Equatable, Sendable {
    /// A custom field the draft adds or renames has an empty (or white-space only) key.
    case emptyKey(UUID)
    /// A custom field the draft adds or renames takes a standard key (Title, UserName, Password, URL, Notes).
    case reservedKey(UUID)
    /// A custom field the draft adds or renames takes the key of another field of the entry (KeePass entry help: the
    /// name "must be unique (within the entry)").
    case duplicateKey(UUID)
    /// `expires` is on with no expiry time.
    case expiryWithoutDate
    /// A protected value that is not UTF-8 text was made plain without new text: a plain value is text.
    case notText(EntryDraftFieldRef)
}

/// Why `EntryDraft.apply` wrote nothing; the database is unchanged.
public enum EntryDraftError: Error, Equatable, Sendable {
    /// `validate()` found these issues.
    case invalid([EntryDraftIssue])
    /// The entry was edited (or its history changed) since the draft was made: make a new draft.
    case entryChanged(UUID)
    /// The LOT-014 edit refused it (entry or group gone, UUID in use).
    case edit(DatabaseEditError)
}

/// An entry being edited: plain values an edit screen binds to, checked by `validate()`, written by `apply`.
/// Fields, tags and expiry are edited here; everything else of the entry (icon, colours, attachments, auto-type,
/// custom data, history, unknown XML) is kept as stored.
public struct EntryDraft: Sendable {
    /// What `apply` writes to.
    public enum Target: Equatable, Sendable {
        /// The entry with this UUID: `apply` updates it.
        case existing(UUID)
        /// A new entry with this UUID, added to the group `parent`.
        case new(parent: UUID, uuid: UUID)
    }

    /// A field's value as the editor shows it. Text is a `String` copy (not wiped), as `EntryValue.text` is.
    public struct Value: Equatable, Sendable {
        /// The value; empty for a protected value that is not UTF-8 text (kept as stored unless replaced).
        public var text: String
        /// Written with `Protected="True"` (XSD `GProtectedData`).
        public var isProtected: Bool

        /// A value.
        public init(text: String, isProtected: Bool) {
            self.text = text
            self.isProtected = isProtected
        }
    }

    /// A custom string field of the draft.
    public struct CustomField: Identifiable, Sendable {
        /// Identifies the field in the draft (for lists and `EntryDraftIssue`); not stored in the file.
        public let id: UUID
        /// `Key`; case-sensitive.
        public var key: String
        /// `Value` as text.
        public var text: String
        /// Written with `Protected="True"`.
        public var isProtected: Bool
        /// Index in the stored entry's fields; nil for a field the draft adds.
        let origin: Int?

        /// A new field.
        public init(key: String, text: String, isProtected: Bool) {
            self.init(id: UUID(), key: key, text: text, isProtected: isProtected, origin: nil)
        }

        init(id: UUID, key: String, text: String, isProtected: Bool, origin: Int?) {
            self.id = id
            self.key = key
            self.text = text
            self.isProtected = isProtected
            self.origin = origin
        }
    }

    /// What `apply` writes to.
    public let target: Target
    /// `Title`.
    public var title: Value
    /// `UserName`.
    public var userName: Value
    /// `Password`.
    public var password: Value
    /// `URL`.
    public var url: Value
    /// `Notes`.
    public var notes: Value
    /// The other string fields, in stored order, then the added ones. A file may repeat a standard key: its later
    /// occurrences are listed here, as read.
    public var customFields: [CustomField]
    /// `Tags`: stored as `Entry.tagList` normalises them; compared as a set (order and repeats are no change).
    public var tags: [String]
    /// `Times/Expires`.
    public var expires: Bool
    /// `Times/ExpiryTime`; kept when `expires` is turned off.
    public var expiryTime: KDBXTimestamp?

    /// The stored entry (or the blank new one) the draft compares with and writes over.
    let base: Entry

    /// A draft of the entry with this UUID; nil when it is not in the tree.
    public init?(editing uuid: UUID, in database: Database) {
        guard let entry = database.entry(uuid) else { return nil }
        self.init(target: .existing(uuid), base: entry, meta: database.meta)
    }

    /// A blank draft for a new entry in the group `parent`, with a fresh UUID: the five standard fields, the vault's
    /// default user name (XSD `Meta/DefaultUserName`, "used by default for new entries") and its protection settings.
    public init(newEntryIn parent: UUID, of database: Database) {
        let protection = Self.protection(database.meta)
        let fields = StandardField.allCases.map { field in
            let text = field == .userName ? database.meta.defaultUserName : ""
            return EntryField(key: field.rawValue, value: Self.value(text, protected: protection[field] ?? false))
        }
        let entry = Entry(fields: fields)
        self.init(target: .new(parent: parent, uuid: entry.uuid), base: entry, meta: database.meta)
    }

    private init(target: Target, base: Entry, meta: Meta) {
        self.target = target
        self.base = base
        let protection = Self.protection(meta)
        let firsts = Self.standardIndices(base.fields)
        func standard(_ field: StandardField) -> Value {
            guard let index = firsts[field] else { return Value(text: "", isProtected: protection[field] ?? false) }
            let value = base.fields[index].value
            return Value(text: value.text ?? "", isProtected: value.isProtected)
        }
        title = standard(.title)
        userName = standard(.userName)
        password = standard(.password)
        url = standard(.url)
        notes = standard(.notes)
        let standardSlots = Set(firsts.values)
        customFields = base.fields.enumerated().filter { !standardSlots.contains($0.offset) }.map { index, field in
            CustomField(id: UUID(), key: field.key, text: field.value.text ?? "", isProtected: field.value.isProtected,
                        origin: index)
        }
        tags = base.tagList
        expires = base.times?.expires ?? false
        expiryTime = base.times?.expiry
    }

    // MARK: Reading

    /// The value of a standard field.
    public subscript(field: StandardField) -> Value {
        get {
            switch field {
            case .title: title
            case .userName: userName
            case .password: password
            case .url: url
            case .notes: notes
            }
        }
        set {
            switch field {
            case .title: title = newValue
            case .userName: userName = newValue
            case .password: password = newValue
            case .url: url = newValue
            case .notes: notes = newValue
            }
        }
    }

    /// True when `apply` would write something: a field, a tag list, the expiry or a protection flag differs from the
    /// stored entry (for a new entry, from the blank draft).
    public var hasChanges: Bool {
        build(onto: base).changed
    }

    /// The issues that keep the draft from being applied, in field order; empty when it can be applied.
    /// Only keys the draft adds or renames are checked: keys a file already repeats stay as read.
    public func validate() -> [EntryDraftIssue] {
        var issues: [EntryDraftIssue] = []
        for field in StandardField.allCases where notText(self[field], stored: storedStandard(field)) {
            issues.append(.notText(.standard(field)))
        }
        let keys = customFields.map(\.key)
        let storedFields = storedCustomFields()
        for (position, field) in customFields.enumerated() {
            let stored = storedFields[position]?.field
            if stored?.key != field.key {
                if field.key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    issues.append(.emptyKey(field.id))
                } else if StandardField.keys.contains(field.key) {
                    issues.append(.reservedKey(field.id))
                } else if keys.enumerated().contains(where: { $0.offset != position && $0.element == field.key }) {
                    issues.append(.duplicateKey(field.id))
                }
            }
            if notText(Value(text: field.text, isProtected: field.isProtected), stored: stored) {
                issues.append(.notText(.custom(field.id)))
            }
        }
        if expires, expiryTime == nil { issues.append(.expiryWithoutDate) }
        return issues
    }

    // MARK: Applying

    /// Writes the draft: a new entry is added to its group (LOT-014 `add`: times set to `now`); an existing one is
    /// updated (LOT-014 `update`: the stored state goes into the history, the history limits apply, the modification
    /// time becomes `now`) only when something changed. Returns whether anything was written.
    @discardableResult
    public func apply(to database: inout Database, now: KDBXTimestamp) throws(EntryDraftError) -> Bool {
        let issues = validate()
        guard issues.isEmpty else { throw .invalid(issues) }
        switch target {
        case .existing(let uuid):
            guard let current = database.entry(uuid) else { throw .edit(.unknownEntry(uuid)) }
            // Another edit of what the draft edits since it was made: writing the draft would undo it. Anything else
            // changed since (icon, attachments, history, place) is kept: the draft is written over the current entry.
            guard Self.sameEditedContent(current, base) else { throw .entryChanged(uuid) }
            let built = build(onto: current)
            guard built.changed else { return false }
            do throws(DatabaseEditError) {
                try database.update(built.entry, now: now)
            } catch {
                throw .edit(error)
            }
        case .new(let parent, _):
            do throws(DatabaseEditError) {
                try database.add(build(onto: base).entry, to: parent, now: now)
            } catch {
                throw .edit(error)
            }
        }
        return true
    }
}
