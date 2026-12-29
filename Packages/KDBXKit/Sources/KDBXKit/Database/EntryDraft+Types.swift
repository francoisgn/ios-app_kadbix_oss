// SPDX-License-Identifier: MPL-2.0
import Foundation

// The values, issues and errors of an `EntryDraft` (LOT-040 part 1, docs/lots/LOT-040-edit-screens.md; sources in
// EntryDraft.swift).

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

    /// The five keys, compared as `Entry.field` compares keys (`String ==`, canonical equivalence).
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
    /// A custom field the draft adds or renames has a key that starts or ends with white space (`" PIN"`): refused
    /// rather than trimmed, so the key stored is the key typed.
    case untrimmedKey(UUID)
    /// A custom field the draft adds or renames takes a standard key (Title, UserName, Password, URL, Notes), or
    /// one KeePass takes as equal to it (`Paßword`).
    case reservedKey(UUID)
    /// A custom field the draft adds or renames takes the key of another field of the entry (KeePass entry help: the
    /// name "must be unique (within the entry)"), or one KeePass takes as equal to it (`Straße`, `Strasse`; KDBX-NOTES G31).
    case duplicateKey(UUID)
    /// A value written in clear holds a character XML 1.0 cannot carry (a control character other than tab, LF and
    /// CR, U+FFFE, U+FFFF): the save would refuse it (`DatabaseXMLWriteError.invalidCharacter`).
    case unwritableCharacter(EntryDraftFieldRef)
    /// A custom field's key holds a character XML 1.0 cannot carry.
    case unwritableKey(UUID)
    /// A tag holds a character XML 1.0 cannot carry.
    case unwritableTag(String)
    /// `expires` is on with no expiry time.
    case expiryWithoutDate
    /// A value that is not UTF-8 text (`isNotText`) would be written in clear, copied into a new field, or has text
    /// set without `replace(with:)`: replace or clear it first.
    case notText(EntryDraftFieldRef)
}

/// Why `EntryDraft.apply` wrote nothing; the database is unchanged.
public enum EntryDraftError: Error, Equatable, Sendable {
    /// `validate()` found these issues.
    case invalid([EntryDraftIssue])
    /// The entry's fields, tags or expiry were edited since the draft was made: make a new draft.
    case entryChanged(UUID)
    /// This entry moved into the recycle bin since the draft was made, or the group a new entry goes to is the bin or
    /// inside it (KDBX-NOTES G23): restore it, or pick another group.
    case inRecycleBin(UUID)
    /// The LOT-014 edit refused it (entry or group gone, UUID in use).
    case edit(DatabaseEditError)
}

extension EntryDraft {
    /// What `apply` writes to.
    public enum Target: Equatable, Sendable {
        /// The entry with this UUID: `apply` updates it.
        case existing(UUID)
        /// A new entry with this UUID, added to the group `parent`.
        case new(parent: UUID, uuid: UUID)
    }

    /// A field's value as the editor shows it. Text is a `String` copy (not wiped), as `EntryValue.text` is.
    public struct Value: Equatable, Sendable {
        /// The value. While `isNotText`, it is empty and not written: `replace(with:)` or `clear()` changes the value.
        public var text: String
        /// Written with `Protected="True"` (XSD `GProtectedData`).
        public var isProtected: Bool
        /// True while the value is the stored protected bytes that are not UTF-8 (shown as empty `text`, kept byte for
        /// byte): the editor offers to replace or clear it. Only `replace(with:)` and `clear()` end it, so a binding
        /// that writes the same text back cannot drop the bytes.
        public fileprivate(set) var isNotText = false

        /// A value.
        public init(text: String, isProtected: Bool) {
            self.text = text
            self.isProtected = isProtected
        }

        init(_ stored: EntryValue) {
            text = stored.text ?? ""
            isProtected = stored.isProtected
            isNotText = stored.text == nil
        }

        /// Replaces the value, a value that is not text included, with `text`.
        public mutating func replace(with text: String) {
            self.text = text
            isNotText = false
        }

        /// Replaces the value, a value that is not text included, with the empty text.
        public mutating func clear() {
            replace(with: "")
        }

        /// Equal when the text has the same UTF-8 bytes (not only canonically equivalent, as `String ==` is) and the
        /// flags are equal: an editor comparing values sees the change `apply` writes.
        public static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.text.utf8.elementsEqual(rhs.text.utf8) && lhs.isProtected == rhs.isProtected && lhs.isNotText == rhs.isNotText
        }
    }

    /// A custom string field of the draft.
    public struct CustomField: Identifiable, Sendable {
        /// Identifies the field in this draft (lists, `EntryDraftIssue`); not stored in the file. A field whose id the
        /// draft did not hand out (from another draft) counts as added.
        public let id: UUID
        /// `Key`; case-sensitive.
        public var key: String
        /// `Value` as text. While `isNotText`, it is empty and not written: `replace(with:)` or `clear()` changes the
        /// value.
        public var text: String
        /// Written with `Protected="True"`.
        public var isProtected: Bool
        /// True while the value is the stored protected bytes that are not UTF-8, as `Value.isNotText`.
        public fileprivate(set) var isNotText = false
        /// The file holds this value as a one-time-password secret: it stays one for the editor under another name, so a
        /// stray key in the name does not show the seed.
        private let isStoredSecret: Bool

        /// A new field.
        public init(key: String, text: String, isProtected: Bool) {
            id = UUID()
            isStoredSecret = false
            self.key = key
            self.text = text
            self.isProtected = isProtected
        }

        init(_ stored: EntryField) {
            id = UUID()
            isStoredSecret = EntryField.isOneTimePasswordSecret(stored.key)
            key = stored.key
            text = stored.value.text ?? ""
            isProtected = stored.value.isProtected
            isNotText = stored.value.text == nil
        }

        /// Replaces the value, a value that is not text included, with `text`.
        public mutating func replace(with text: String) {
            self.text = text
            isNotText = false
        }

        /// Replaces the value, a value that is not text included, with the empty text.
        public mutating func clear() {
            replace(with: "")
        }

        /// An editor hides the value until asked: a protected one, and a one-time-password secret even when the file
        /// stores it in clear (`isProtected`, what the file gets, is left as stored).
        public var hidesValue: Bool { isProtected || isOneTimePasswordSecret }

        /// The field holds a one-time-password secret (`EntryField.isOneTimePasswordSecret`), by its name or by the name
        /// the file gave it.
        public var isOneTimePasswordSecret: Bool { isStoredSecret || EntryField.isOneTimePasswordSecret(key) }

        /// Whether an editor locks the value, `shown` in clear or not: a hidden one-time-password secret is edited
        /// once shown. In a secure field, iOS replaces the whole value at the first key after focus, and offers to
        /// save it in its own password store (both seen on iOS 27.3); a lost seed often exists nowhere else.
        public func isLocked(shown: Bool) -> Bool {
            isOneTimePasswordSecret && !shown && !text.isEmpty
        }

        var value: Value {
            var value = Value(text: text, isProtected: isProtected)
            value.isNotText = isNotText
            return value
        }
    }
}
