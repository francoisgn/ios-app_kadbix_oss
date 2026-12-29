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
// - XSD `TTimes/LastAccessTime`: "an access is not considered to be a database change", so an edit leaves it;
// - XML 1.0 §2.2 `Char`, through the writer's own check (`DatabaseXMLWriter.canWrite`);
// - the recycle bin rules of LOT-014 (KDBX-NOTES G23, G24).
// Whether text changed is decided on UTF-8 bytes: `String ==` is canonical equivalence, so a password retyped in
// another Unicode normal form would read as unchanged and be lost. Stored keys are matched as `Entry.field` matches them;
// a typed one is also refused when KeePass would take it as another (`comparableKey`).

/// An entry being edited: plain values an edit screen binds to, checked by `validate()`, written by `apply`.
/// Fields, tags and expiry are edited here; everything else of the entry (icon, colours, attachments, auto-type,
/// custom data, history, unknown XML) is kept as stored.
public struct EntryDraft: Sendable {
    /// What `apply` writes to.
    public private(set) var target: Target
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
    /// The stored field each custom field this draft handed out edits, by field id. Owned by the draft: a field
    /// carried from another draft has an id not in it, and counts as added.
    let origins: [UUID: Int]
    /// Whether the entry was in the recycle bin when the draft was made.
    let baseInRecycleBin: Bool

    /// A draft of the entry with this UUID; nil when it is not in the tree.
    public init?(editing uuid: UUID, in database: Database) {
        guard let entry = database.entry(uuid) else { return nil }
        self.init(target: .existing(uuid), base: entry, meta: database.meta,
                  inRecycleBin: database.canRestore(.entry(uuid)))
    }

    /// A blank draft for a new entry in the group `parent`, with a fresh UUID: the five standard fields, the vault's
    /// default user name (XSD `Meta/DefaultUserName`, "used by default for new entries") and its protection settings.
    /// The password starts empty (docs/DECISIONS.md `entry.new_password_empty`).
    public init(newEntryIn parent: UUID, of database: Database) {
        let protection = Self.protection(database.meta)
        let fields = StandardField.allCases.map { field in
            let text = field == .userName ? database.meta.defaultUserName : ""
            return EntryField(key: field.rawValue, value: Self.value(text, protected: protection[field] ?? false))
        }
        let entry = Entry(fields: fields)
        self.init(target: .new(parent: parent, uuid: entry.uuid), base: entry, meta: database.meta, inRecycleBin: false)
    }

    private init(target: Target, base: Entry, meta: Meta, inRecycleBin: Bool) {
        self.target = target
        self.base = base
        baseInRecycleBin = inRecycleBin
        let protection = Self.protection(meta)
        let firsts = Self.standardIndices(base.fields)
        func standard(_ field: StandardField) -> Value {
            guard let index = firsts[field] else { return Value(text: "", isProtected: protection[field] ?? false) }
            return Value(base.fields[index].value)
        }
        title = standard(.title)
        userName = standard(.userName)
        password = standard(.password)
        url = standard(.url)
        notes = standard(.notes)
        let standardSlots = Set(firsts.values)
        let customs = base.fields.indices.filter { !standardSlots.contains($0) }.map { ($0, CustomField(base.fields[$0])) }
        customFields = customs.map(\.1)
        origins = Dictionary(uniqueKeysWithValues: customs.map { ($0.1.id, $0.0) })
        tags = base.tagList
        expires = base.times?.expires ?? false
        expiryTime = base.times?.expiry
    }

    /// Sends a new entry to another group; the draft of an existing entry does not change (`Database.move` moves it).
    public mutating func setGroup(_ parent: UUID) {
        if case .new(_, let uuid) = target { target = .new(parent: parent, uuid: uuid) }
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
    /// Only keys the draft adds or renames are checked for emptiness, spaces and repeats: keys a file already repeats,
    /// or that KeePass takes as equal, stay as read.
    public func validate() -> [EntryDraftIssue] {
        var issues: [EntryDraftIssue] = []
        for field in StandardField.allCases {
            issues += Self.valueIssues(self[field], stored: true, ref: .standard(field))
        }
        let keys = customFields.map { Self.comparableKey($0.key) }
        let storedFields = storedCustomFields()
        for (position, field) in customFields.enumerated() {
            let stored = storedFields[position]?.field
            if stored.map({ Self.sameBytes($0.key, field.key) }) != true {
                if field.key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    issues.append(.emptyKey(field.id))
                } else if field.key.trimmingCharacters(in: .whitespacesAndNewlines) != field.key {
                    issues.append(.untrimmedKey(field.id))
                } else if StandardField.keys.contains(keys[position]) {
                    issues.append(.reservedKey(field.id))
                } else if keys.enumerated().contains(where: { $0.offset != position && $0.element == keys[position] }) {
                    issues.append(.duplicateKey(field.id))
                }
            }
            if !DatabaseXMLWriter.canWrite(field.key) {
                issues.append(.unwritableKey(field.id))
            }
            issues += Self.valueIssues(field.value, stored: stored != nil, ref: .custom(field.id))
        }
        issues += tags.filter { !DatabaseXMLWriter.canWrite($0) }.map { .unwritableTag($0) }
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
            // Deleted into the bin since the draft was made: an edit there would be silent; restoring comes first.
            if !baseInRecycleBin, database.canRestore(.entry(uuid)) {
                throw .inRecycleBin(uuid)
            }
            // Another edit of what the draft edits since it was made: writing the draft would undo it. Anything else
            // changed since (icon, attachments, history, place, times) is kept: the draft is written over the current
            // entry.
            guard Self.sameEditedContent(current, base) else { throw .entryChanged(uuid) }
            let built = build(onto: current)
            guard built.changed else { return false }
            do throws(DatabaseEditError) {
                try database.update(built.entry, now: now)
            } catch {
                throw .edit(error)
            }
        case .new(let parent, _):
            if database.isInRecycleBin(group: parent) { throw .inRecycleBin(parent) }
            do throws(DatabaseEditError) {
                try database.add(build(onto: base).entry, to: parent, now: now)
            } catch {
                throw .edit(error)
            }
        }
        return true
    }
}
