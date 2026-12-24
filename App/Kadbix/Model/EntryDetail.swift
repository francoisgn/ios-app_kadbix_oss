// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit

/// What the entry screen shows (LOT-025 part 1, #34): the standard fields in a fixed order, then the custom fields in
/// document order; secrets masked until revealed (the view decides), never in descriptions (AGENTS.md §3.8).
/// Field keys: KeePass's standard strings Title, UserName, Password, URL, Notes (docs/specs/README.md, XSD
/// `TEntry/String`); one-time-password fields (`otp`, `TOTP Seed`, `TOTP Settings`, `TimeOtp-*`, `HmacOtp-*`: the
/// engine's `EntryField.isOneTimePassword`, docs/specs/KDBX-NOTES.md G11) are not listed: they give the one row
/// of the code (`oneTimeCode`, part 2).
struct EntryDetail: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    enum Kind: Equatable, Sendable {
        case text
        case secret
        case url
        case notes
    }

    /// What a row shows of its value.
    enum FieldDisplay: Equatable {
        /// The value is empty: "Empty", even for a protected field, which has nothing to hide and no eye button
        /// (CodeRabbit review of #216).
        case empty
        /// Dots: a hidden value with text, or a value that is not text (never shown).
        case masked
        /// The value in clear.
        case clear(String)
    }

    struct Field: Identifiable {
        /// The position: unique even when a file repeats a key (review round 1).
        let id: Int
        let key: String
        let kind: Kind
        /// Masked until revealed: the password, and any value the file protects, standard fields included (a user can
        /// protect the user name, URL or notes in KeePass: review round 1).
        var isMasked: Bool { kind == .secret || value.isProtected }
        /// Whether `key` is one of KeePass's standard names (the view localises those).
        let isStandard: Bool
        fileprivate let value: EntryValue

        /// The value as text (a copy: not wiped; held only while the screen shows it).
        var text: String? { value.text }
        /// A copy button (#167): only for a value with text to copy; an empty custom field or a value that is not text
        /// (non-UTF-8 protected bytes) has none.
        var canCopy: Bool { text?.isEmpty == false }
        /// An eye button (#167): a hidden value with something to show.
        var canReveal: Bool { isMasked && canCopy }

        /// The value as the row shows it, `revealed` when its eye button shows it.
        func display(revealed: Bool) -> FieldDisplay {
            guard let text else { return .masked }
            if text.isEmpty { return .empty }
            return isMasked && !revealed ? .masked : .clear(text)
        }
    }

    let title: String
    /// Filled fields: the filled standard ones in KeePass order, then the custom ones (shown on top).
    let fields: [Field]
    /// Standard fields that are empty, in KeePass order: always listed, dimmed, below (owner feedback F5, #127).
    let emptyStandard: [String]
    /// The one-time code's row; nil for an entry without one.
    let oneTimeCode: OneTimeCode?
    let tags: [String]
    let modified: Date?
    let created: Date?

    static let standardOrder = ["UserName", "Password", "URL", "Notes"]

    init(_ entry: Entry) {
        title = entry.field("Title")?.value.text ?? ""
        var fields: [Field] = []
        var empty: [String] = []
        func add(_ key: String, _ kind: Kind, standard: Bool, _ value: EntryValue) {
            fields.append(Field(id: fields.count, key: key, kind: kind, isStandard: standard, value: value))
        }
        for key in Self.standardOrder {
            // A missing or empty standard field goes to the empty group; a value that is not text (non-UTF-8 protected
            // bytes) counts as filled: listed, masked, and copies nothing.
            // White space only counts as empty for plain, non-secret fields; a password or a protected value made of
            // spaces is a real secret: masked and copyable (review round 2 of #128).
            let isSecret = key == "Password" || entry.field(key)?.value.isProtected == true
            guard let field = entry.field(key),
                  (isSecret ? field.value.text : field.value.text?.trimmingCharacters(in: .whitespacesAndNewlines)) != ""
            else {
                empty.append(key)
                continue
            }
            add(key, Self.standardKind(key), standard: true, field.value)
        }
        for field in entry.fields where !Self.isStandard(field.key) && !Self.isOTP(field.key) {
            add(field.key, field.value.isProtected ? .secret : .text, standard: false, field.value)
        }
        self.fields = fields
        emptyStandard = empty
        oneTimeCode = OneTimeCode(entry)
        tags = entry.tagList
        modified = entry.times?.lastModification?.date
        created = entry.times?.creation?.date
    }

    /// The fields above the code's row: the user name and the password, which a sign-in asks for just before the code.
    var fieldsBeforeCode: ArraySlice<Field> {
        fields.prefix { $0.isStandard && ($0.key == "UserName" || $0.key == "Password") }
    }
    /// The fields below it.
    var fieldsAfterCode: ArraySlice<Field> { fields.dropFirst(fieldsBeforeCode.count) }

    /// What a copy can take from the screen: another value anywhere in it, and a "Copied" mark may no longer be true.
    struct Copyable: Equatable {
        fileprivate let fields: [Field]
        fileprivate let code: OneTimeCode?

        static func == (lhs: Self, rhs: Self) -> Bool {
            let sameFields = lhs.fields.elementsEqual(rhs.fields) { $0.key == $1.key && $0.value.hasSameBytes(as: $1.value) }
            switch (lhs.code, rhs.code) {
            case (nil, nil): return sameFields
            case (let left?, let right?): return sameFields && left.isSame(as: right)
            default: return false
            }
        }
    }
    var copyable: Copyable { Copyable(fields: fields, code: oneTimeCode) }

    static func isStandard(_ key: String) -> Bool { key == "Title" || standardOrder.contains(key) }

    /// One-time-password fields (the engine's `EntryField.isOneTimePassword`, KDBX-NOTES G11): shown as a code
    /// (`oneTimeCode`), not as raw fields. Any other custom field, "TOTP backup codes" included, is listed.
    static func isOTP(_ key: String) -> Bool {
        EntryField.isOneTimePassword(key)
    }

    private static func standardKind(_ key: String) -> Kind {
        switch key {
        case "Password": .secret
        case "URL": .url
        case "Notes": .notes
        default: .text
        }
    }

    /// A URL the app may open: http or https with an ASCII host, and no user, password or backslash: a URL written to
    /// look like one site and open another (a look-alike letter, `apple.com@evil`) is copied, never opened (review
    /// round 1). KeePass URL fields can hold `cmd://` commands, field references or other schemes; those are copied
    /// too. The button names the host that opens (`openHost`).
    static func openableURL(_ text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.contains("\\"), let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https", let host = url.host(), !host.isEmpty,
              host.unicodeScalars.allSatisfy(\.isASCII), !host.contains("%"),
              url.user() == nil, url.password() == nil else { return nil }
        return url
    }

    /// The host the browser will reach (ASCII, see `openableURL`) and its port, for the button.
    static func openHost(_ url: URL) -> String {
        (url.host() ?? "") + (url.port.map { ":\($0)" } ?? "")
    }

    /// Never a value: only the title and the field names.
    var description: String { "EntryDetail(\(fields.map(\.key).joined(separator: ", ")))" }
    var debugDescription: String { description }
    var customMirror: Mirror { Mirror(self, children: ["fields": fields.map(\.key)], displayStyle: .struct) }
}
