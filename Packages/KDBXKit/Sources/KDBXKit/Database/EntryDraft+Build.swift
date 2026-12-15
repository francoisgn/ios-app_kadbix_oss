// SPDX-License-Identifier: MPL-2.0
import Foundation

// LOT-040 part 1: how an `EntryDraft` becomes an entry (docs/lots/LOT-040-edit-screens.md; sources in EntryDraft.swift).

extension EntryDraft {
    /// `current` (the stored entry, with the same fields, tags and expiry as `base`) as the draft describes it, and
    /// whether that differs from `base`. Everything the draft does not edit is `current`'s.
    func build(onto current: Entry) -> (entry: Entry, changed: Bool) {
        var changed = false
        var entry = current
        entry.fields = buildFields(changed: &changed)
        if Self.tagSet(tags) != Self.tagSet(base.tagList) {
            entry.tagList = tags
            changed = true
        }
        var times = current.times ?? Times()
        if expires != (base.times?.expires ?? false) {
            times.expires = expires
            changed = true
        }
        if expiryTime != base.times?.expiry {
            times.expiry = expiryTime
            changed = true
        }
        if current.times != nil || times.expires != nil || times.expiry != nil { entry.times = times }
        return (entry, changed)
    }

    /// The entry's fields: stored fields keep their place and, when unchanged, their stored value byte for byte (a field
    /// keeps its unknown XML when edited or renamed); added standard fields follow, then added custom fields.
    func buildFields(changed: inout Bool) -> [EntryField] {
        let firsts = Self.standardIndices(base.fields)
        let slotOf = Dictionary(firsts.map { ($0.value, $0.key) }, uniquingKeysWith: { first, _ in first })
        var kept: [Int: CustomField] = [:]
        var added: [CustomField] = []
        for (field, stored) in zip(customFields, storedCustomFields()) {
            if let stored {
                kept[stored.index] = field
            } else {
                added.append(field)
            }
        }
        var fields: [EntryField] = []
        for (index, stored) in base.fields.enumerated() {
            if let standard = slotOf[index] {
                fields.append(merged(stored, key: stored.key, value: self[standard], changed: &changed))
            } else if let field = kept[index] {
                fields.append(merged(stored, key: field.key, value: field.value, changed: &changed))
            } else {
                changed = true
            }
        }
        for field in StandardField.allCases where firsts[field] == nil && !self[field].text.isEmpty {
            let value = self[field]
            fields.append(EntryField(key: field.rawValue, value: Self.value(value.text, protected: value.isProtected)))
            changed = true
        }
        for field in added {
            fields.append(EntryField(key: field.key, value: Self.value(field.text, protected: field.isProtected)))
            changed = true
        }
        return fields
    }

    /// `stored` with this key and value: its unknown XML stays; an unchanged value (same UTF-8 bytes, same flag) or one
    /// that is not text (`isNotText`) keeps the stored value byte for byte.
    func merged(_ stored: EntryField, key: String, value: Value, changed: inout Bool) -> EntryField {
        var field = stored
        if !Self.sameBytes(key, stored.key) {
            field.key = key
            changed = true
        }
        let sameText = stored.value.text.map { Self.sameBytes($0, value.text) } ?? false
        if !value.isNotText, !sameText || value.isProtected != stored.value.isProtected {
            field.value = Self.value(value.text, protected: value.isProtected)
            changed = true
        }
        return field
    }

    /// True when the two states hold the same fields (key, value bytes, protection, order), tags and expiry: what a
    /// draft edits.
    static func sameEditedContent(_ lhs: Entry, _ rhs: Entry) -> Bool {
        func bytes(_ value: EntryValue) -> [UInt8] {
            switch value {
            case .plain(let text): Array(text.utf8)
            case .protected(let secret): secret.bytes
            }
        }
        guard lhs.fields.count == rhs.fields.count, sameBytes(lhs.tags, rhs.tags), lhs.times?.expires == rhs.times?.expires,
              lhs.times?.expiry == rhs.times?.expiry else { return false }
        return zip(lhs.fields, rhs.fields).allSatisfy { left, right in
            sameBytes(left.key, right.key) && left.value.isProtected == right.value.isProtected
                && bytes(left.value) == bytes(right.value)
        }
    }

    /// For each custom field, the stored field it edits; nil for an added one. Only ids this draft handed out have a
    /// stored field (`origins`), and only the first field with an id: a copy of a field counts as added.
    func storedCustomFields() -> [(index: Int, field: EntryField)?] {
        var claimed = Set<UUID>()
        return customFields.map { field in
            guard let origin = origins[field.id], claimed.insert(field.id).inserted else { return nil }
            return (origin, base.fields[origin])
        }
    }

    /// The issues of one value: not text and written in clear, copied (`stored` false: the field is added) or given
    /// text without `replace(with:)`; or written in clear with a character XML cannot carry. A protected value is
    /// masked, so any text goes.
    static func valueIssues(_ value: Value, stored: Bool, ref: EntryDraftFieldRef) -> [EntryDraftIssue] {
        if value.isNotText {
            return value.isProtected && stored && value.text.isEmpty ? [] : [.notText(ref)]
        }
        return value.isProtected || DatabaseXMLWriter.canWrite(value.text) ? [] : [.unwritableCharacter(ref)]
    }

    /// Whether the group (nil: none) is the recycle bin or inside it (LOT-014, KDBX-NOTES G23 and G24).
    static func isInRecycleBin(group uuid: UUID?, of database: Database) -> Bool {
        let index = TreeIndex(database.root)
        guard let uuid, let bin = database.binUUID(index), let binPath = index.groupPath(bin),
              let path = index.groupPath(uuid) else { return false }
        return path.starts(with: binPath)
    }

    /// Tags as `Entry.tagList` stores them (split, trimmed, empty items and canonical repeats dropped), as a set of
    /// UTF-8 byte strings: both sides of a comparison go through the same normalisation.
    static func tagSet(_ tags: [String]) -> Set<[UInt8]> {
        Set(TagList.split(TagList.join(tags)).map { Array($0.utf8) })
    }

    /// Equal as stored: the same UTF-8 bytes, not only canonically equivalent (`String ==`).
    static func sameBytes(_ lhs: String, _ rhs: String) -> Bool {
        lhs.utf8.elementsEqual(rhs.utf8)
    }

    static func value(_ text: String, protected: Bool) -> EntryValue {
        protected ? .secret(text) : .plain(text)
    }

    /// The index of the first field with each standard key (keys are case-sensitive, `Entry.field`).
    static func standardIndices(_ fields: [EntryField]) -> [StandardField: Int] {
        var indices: [StandardField: Int] = [:]
        for (index, field) in fields.enumerated() {
            if let standard = StandardField(rawValue: field.key), indices[standard] == nil { indices[standard] = index }
        }
        return indices
    }

    /// Whether a new value of each standard field is protected (XSD `TMemoryProtectionConfig`, KDBX-NOTES G26): the
    /// vault's `Protect…` setting when present; when absent, the password only (KeePass security help: process memory
    /// protection covers "entry passwords, but not user names, notes").
    static func protection(_ meta: Meta) -> [StandardField: Bool] {
        let settings = meta.memoryProtection
        return [
            .title: settings?.protectTitle ?? false,
            .userName: settings?.protectUserName ?? false,
            .password: settings?.protectPassword ?? true,
            .url: settings?.protectURL ?? false,
            .notes: settings?.protectNotes ?? false
        ]
    }
}
