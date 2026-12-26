// SPDX-License-Identifier: MPL-2.0
import Foundation

/// A search in an open vault (LOT-024 part 1; rules in docs/lots/LOT-024-browse-search.md §Search, a project choice):
/// the query is split on white space and every term must appear, ignoring case and accents, in one of the entry's
/// searched values: its plain string fields (Title, UserName, URL, Notes, custom ones) and each of its tags. Never
/// searched, so that typing a secret never reveals which entry holds it (AGENTS.md §3.8): the Password field even when
/// stored unprotected, every protected value, the one-time-password fields, a value that holds a Key URI
/// under any name, field names, history items.
///
/// Values and terms are folded once (`String.folding(options: [.caseInsensitive, .diacriticInsensitive])`, then
/// Unicode canonical composition, Foundation) and compared as UTF-8 bytes: a vault folds its entries once
/// (`EntrySearch.Text`), each keystroke only scans them (docs/PERFORMANCE.md, search budget).
public struct EntrySearch: Sendable, Equatable {
    /// The query's terms, folded, as UTF-8, in order; none is empty.
    private let terms: [[UInt8]]

    /// The query typed by the user: split on white space. A term that folds to nothing (only nonspacing marks, #164) is
    /// dropped: it would be found in every value.
    public init(_ text: String) {
        terms = text.split(whereSeparator: \.isWhitespace).compactMap { term in
            var bytes: [UInt8] = []
            Self.appendFolded(String(term), to: &bytes)
            return bytes.isEmpty ? nil : bytes
        }
    }

    /// No term: the query matches nothing (the caller shows the plain listing instead).
    public var isEmpty: Bool { terms.isEmpty }

    /// True when every term appears in a searched value of `entry`. Folds the entry: for one entry only; a vault keeps
    /// each entry's `Text`.
    public func matches(_ entry: Entry) -> Bool {
        matches(Text(entry))
    }

    /// True when every term appears in one of the values `text` was folded from.
    public func matches(_ text: Text) -> Bool {
        !isEmpty && terms.allSatisfy { text.contains($0) }
    }

    /// The searched values of one entry, folded once: kept by the caller for as long as the vault is open. It holds
    /// no secret (only the values a search reads, see `EntrySearch`).
    public struct Text: Sendable {
        /// The folded values as UTF-8, each followed by a line feed: a term holds no white space, so it never spans
        /// two values.
        private let bytes: [UInt8]

        /// Folds the values a search reads in `entry`.
        public init(_ entry: Entry) {
            var bytes: [UInt8] = []
            for value in EntrySearch.searchedValues(entry) {
                EntrySearch.appendFolded(value, to: &bytes)
                bytes.append(0x0A)
            }
            self.bytes = bytes
        }

        /// Whether `needle` appears in the text; an empty one never does.
        func contains(_ needle: [UInt8]) -> Bool {
            bytes.withUnsafeBufferPointer { haystack in
                needle.withUnsafeBufferPointer { needle in
                    guard let first = needle.first, needle.count <= haystack.count else { return false }
                    var start = 0
                    let last = haystack.count - needle.count
                    while start <= last {
                        if haystack[start] == first {
                            var offset = 1
                            while offset < needle.count && haystack[start + offset] == needle[offset] { offset += 1 }
                            if offset == needle.count { return true }
                        }
                        start += 1
                    }
                    return false
                }
            }
        }
    }

    /// Appends `value` folded, as UTF-8: case and accents removed (Foundation's folding), composed (NFC) so that
    /// canonically equivalent text folds alike (a decomposed accent, Hangul jamo), then every remaining nonspacing mark
    /// (general category Mn: Arabic harakat, Hebrew niqqud, Thai tone marks, the Devanagari nukta), which the folding
    /// keeps but `range(of:options: .diacriticInsensitive)` ignores. ASCII text, most of a vault, only needs its
    /// letters lowered: the same result without Foundation's folding, which dominates the cost of opening a large vault
    /// (docs/PERFORMANCE.md).
    static func appendFolded(_ value: String, to bytes: inout [UInt8]) {
        let utf8 = value.utf8
        if utf8.allSatisfy({ $0 < 0x80 }) {
            bytes += utf8.lazy.map { (0x41...0x5A).contains($0) ? $0 | 0x20 : $0 }
        } else {
            let composed = value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
                .precomposedStringWithCanonicalMapping
            for scalar in composed.unicodeScalars where scalar.properties.generalCategory != .nonspacingMark {
                bytes += scalar.utf8
            }
        }
    }

    /// The values a search reads: plain fields that hold neither the password nor one-time-password data, then each tag
    /// (`Entry.tagList`, so that a term never spans the separator).
    static func searchedValues(_ entry: Entry) -> [String] {
        let fields: [String] = entry.fields.compactMap { field in
            guard field.key != "Password", !EntryField.isOneTimePassword(field.key),
                  case .plain(let value) = field.value, !EntryField.holdsKeyURI(value) else { return nil }
            return value
        }
        // The whole string first: a separator inside a Key URI would make its seed a tag of its own.
        return EntryField.holdsKeyURI(entry.tags) ? fields : fields + entry.tagList
    }
}
