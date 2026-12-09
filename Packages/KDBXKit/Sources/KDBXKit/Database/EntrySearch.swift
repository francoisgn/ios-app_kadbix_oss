// SPDX-License-Identifier: MPL-2.0
import Foundation

/// A search in an open vault (LOT-024 part 1; rules in docs/lots/LOT-024-browse-search.md §Search, a project choice):
/// the query is split on white space and every term must appear, ignoring case and accents, in one of the entry's
/// searched values: its plain string fields (Title, UserName, URL, Notes, custom ones) and its tags. Never searched,
/// so that typing a secret never reveals which entry holds it (AGENTS.md §3.8): the Password field even when stored
/// unprotected, every protected value, the one-time-password fields, field names, history items.
public struct EntrySearch: Sendable, Equatable {
    /// The query's terms, in order, without white space.
    public let terms: [String]

    public init(_ text: String) {
        terms = text.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    /// No term: the query matches nothing (the caller shows the plain listing instead).
    public var isEmpty: Bool { terms.isEmpty }

    /// True when every term appears in a searched value of `entry`.
    public func matches(_ entry: Entry) -> Bool {
        guard !terms.isEmpty else { return false }
        let values = Self.searchedValues(entry)
        return terms.allSatisfy { term in
            values.contains { $0.range(of: term, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        }
    }

    /// The values a search reads: plain fields that are neither the password nor one-time-password data, then the tags.
    static func searchedValues(_ entry: Entry) -> [String] {
        let fields: [String] = entry.fields.compactMap { field in
            guard field.key != "Password", !EntryField.isOneTimePassword(field.key),
                  case .plain(let value) = field.value else { return nil }
            return value
        }
        return fields + [entry.tags]
    }
}

extension EntryField {
    /// A field of one of the one-time-password conventions (docs/specs/KDBX-NOTES.md G11, docs/specs/README.md §TOTP):
    /// KeePassXC's `otp` URI and legacy `TOTP Seed` / `TOTP Settings`, KeePass's `TimeOtp-*` (TOTP) and `HmacOtp-*`
    /// (HOTP). Their values are seeds or their settings: never searched, shown as a code rather than raw (LOT-025).
    public static func isOneTimePassword(_ key: String) -> Bool {
        key == "otp" || key == "TOTP Seed" || key == "TOTP Settings" || key.hasPrefix("TimeOtp-") || key.hasPrefix("HmacOtp-")
    }
}

extension InheritableSetting {
    /// The setting in force for a group whose parent's is `parent`: `inherit` takes it, `enabled` and `disabled` set it.
    public func resolved(parent: Bool) -> Bool {
        switch self {
        case .inherit: parent
        case .enabled: true
        case .disabled: false
        }
    }
}

extension Optional where Wrapped == InheritableSetting {
    /// An absent element reads as `inherit` (the XSD's "null").
    public func resolved(parent: Bool) -> Bool {
        (self ?? .inherit).resolved(parent: parent)
    }
}
