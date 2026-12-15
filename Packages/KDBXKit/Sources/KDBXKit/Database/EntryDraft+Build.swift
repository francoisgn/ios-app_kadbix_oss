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
        if Set(TagList.split(TagList.join(tags))) != Set(base.tagList) {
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
                let value = Value(text: field.text, isProtected: field.isProtected)
                fields.append(merged(stored, key: field.key, value: value, changed: &changed))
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

    /// `stored` with this key and value: unchanged text and flag keep the stored value (non-UTF-8 bytes included).
    func merged(_ stored: EntryField, key: String, value: Value, changed: inout Bool) -> EntryField {
        var field = stored
        if key != stored.key {
            field.key = key
            changed = true
        }
        let storedText = stored.value.text ?? ""
        if value.text != storedText {
            field.value = Self.value(value.text, protected: value.isProtected)
            changed = true
        } else if value.isProtected != stored.value.isProtected {
            switch stored.value {
            case .plain(let text): field.value = .secret(text)
            case .protected(let secret): field.value = stored.value.text.map { .plain($0) } ?? .protected(secret)
            }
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
        guard lhs.fields.count == rhs.fields.count, lhs.tags == rhs.tags, lhs.times?.expires == rhs.times?.expires,
              lhs.times?.expiry == rhs.times?.expiry else { return false }
        return zip(lhs.fields, rhs.fields).allSatisfy { left, right in
            left.key == right.key && left.value.isProtected == right.value.isProtected && bytes(left.value) == bytes(right.value)
        }
    }

    /// For each custom field, the stored field it edits; nil for an added one. A copy of a field (same origin) counts
    /// as added: only the first field with an origin edits the stored one.
    func storedCustomFields() -> [(index: Int, field: EntryField)?] {
        var claimed = Set<Int>()
        return customFields.map { field in
            guard let origin = field.origin, claimed.insert(origin).inserted else { return nil }
            return (origin, base.fields[origin])
        }
    }

    /// A protected stored value that is not text, kept unchanged in text but asked to be plain.
    func notText(_ value: Value, stored: EntryField?) -> Bool {
        guard let stored, stored.value.isProtected, stored.value.text == nil else { return false }
        return !value.isProtected && value.text.isEmpty
    }

    func storedStandard(_ field: StandardField) -> EntryField? {
        Self.standardIndices(base.fields)[field].map { base.fields[$0] }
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
