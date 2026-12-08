// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit

/// What the entry screen shows (LOT-025 part 1, #34): the standard fields in a fixed order, then the custom fields in
/// document order; secrets masked until revealed (the view decides), never in descriptions (AGENTS.md §3.8).
/// Field keys: KeePass's standard strings Title, UserName, Password, URL, Notes (docs/specs/README.md, XSD
/// `TEntry/String`); TOTP fields (`otp`, `TimeOtp-*`, `HmacOtp-*`: docs/specs/KDBX-NOTES.md G11) wait for part 2.
struct EntryDetail: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    enum Kind: Equatable, Sendable {
        case text
        case secret
        case url
        case notes
    }

    struct Field: Identifiable {
        var id: String { key }
        let key: String
        let kind: Kind
        /// Whether `key` is one of KeePass's standard names (the view localises those).
        let isStandard: Bool
        fileprivate let value: EntryValue

        /// The value as text (a copy: not wiped; held only while the screen shows it).
        var text: String? { value.text }
    }

    let title: String
    let fields: [Field]
    let tags: [String]
    let modified: Date?
    let created: Date?

    static let standardOrder = ["UserName", "Password", "URL", "Notes"]

    init(_ entry: Entry) {
        title = entry.field("Title")?.value.text ?? ""
        var fields: [Field] = []
        for key in Self.standardOrder {
            guard let field = entry.field(key) else { continue }
            // An empty standard field is not listed (KeePass writes all five, often empty).
            guard !(field.value.text ?? "").isEmpty else { continue }
            fields.append(Field(key: key, kind: Self.standardKind(key), isStandard: true, value: field.value))
        }
        for field in entry.fields where !Self.isStandard(field.key) && !Self.isOTP(field.key) {
            fields.append(Field(
                key: field.key, kind: field.value.isProtected ? .secret : .text, isStandard: false, value: field.value))
        }
        self.fields = fields
        tags = entry.tagList
        modified = entry.times?.lastModification?.date
        created = entry.times?.creation?.date
    }

    static func isStandard(_ key: String) -> Bool { key == "Title" || standardOrder.contains(key) }

    /// TOTP / HOTP fields of the three conventions (KDBX-NOTES G11): shown as a code in part 2, not as raw fields.
    static func isOTP(_ key: String) -> Bool {
        key == "otp" || key.hasPrefix("TimeOtp-") || key.hasPrefix("HmacOtp-") || key.hasPrefix("TOTP ")
    }

    private static func standardKind(_ key: String) -> Kind {
        switch key {
        case "Password": .secret
        case "URL": .url
        case "Notes": .notes
        default: .text
        }
    }

    /// A URL the app may open: http or https only. KeePass URL fields can hold `cmd://` commands, field references or
    /// other schemes; those are copied, never opened.
    static func openableURL(_ text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https", url.host() != nil else { return nil }
        return url
    }

    /// Never a value: only the title and the field names.
    var description: String { "EntryDetail(\(fields.map(\.key).joined(separator: ", ")))" }
    var debugDescription: String { description }
    var customMirror: Mirror { Mirror(self, children: ["fields": fields.map(\.key)], displayStyle: .struct) }
}
