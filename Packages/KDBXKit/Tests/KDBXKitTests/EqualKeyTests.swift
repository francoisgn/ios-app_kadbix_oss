// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit
import Testing

/// #340: the editor refuses a custom key KeePass takes as equal to another one of the entry, when it is typed or
/// changed (docs/DECISIONS.md `entry.equal_keys`, KDBX-NOTES G31).
@Suite("Entry draft: keys KeePass takes as equal")
struct EqualKeyTests {
    typealias Base = EntryDraftTests

    /// A vault whose entry has these custom fields only, with the values "0", "1"…
    static func fixture(_ keys: String...) throws -> Base.Fixture {
        var fixture = Base.fixture()
        var entry = try #require(fixture.database.entry(fixture.entry))
        entry.fields.removeAll { !StandardField.keys.contains($0.key) }
        entry.fields += keys.enumerated().map { EntryField(key: $0.element, value: .plain(String($0.offset))) }
        try fixture.database.update(entry, now: Base.earlier)
        return fixture
    }

    /// The issues of a draft that adds `typed` to an entry that has `stored`.
    static func issues(typing typed: String, nextTo stored: String) throws -> (issues: [EntryDraftIssue], id: UUID) {
        let fixture = try fixture(stored)
        var draft = try #require(EntryDraft(editing: fixture.entry, in: fixture.database))
        let field = EntryDraft.CustomField(key: typed, text: "new", isProtected: false)
        draft.customFields.append(field)
        return (draft.validate(), field.id)
    }

    @Test("Strasse next to Straße, and oeuf next to œuf, are duplicates, and nothing is applied", arguments: [
        ("Stra\u{DF}e", "Strasse"), ("Strasse", "Stra\u{DF}e"), ("\u{153}uf", "oeuf"), ("oeuf", "\u{153}uf"),
        ("Token", "Token\u{200D}")
    ])
    func equalKeyRefused(stored: String, typed: String) throws {
        var fixture = try Self.fixture(stored)
        let before = ModelDump.text(fixture.database)
        var draft = try #require(EntryDraft(editing: fixture.entry, in: fixture.database))
        draft.customFields.append(.init(key: typed, text: "new", isProtected: false))
        let issues = [EntryDraftIssue.duplicateKey(draft.customFields[1].id)]
        #expect(draft.validate() == issues)
        #expect(throws: EntryDraftError.invalid(issues)) { try draft.apply(to: &fixture.database, now: Base.now) }
        #expect(ModelDump.text(fixture.database) == before)
    }

    @Test("Token next to token stays valid, and both are saved")
    func caseStaysDistinct() throws {
        var fixture = try Self.fixture("token")
        var draft = try #require(EntryDraft(editing: fixture.entry, in: fixture.database))
        draft.customFields.append(.init(key: "Token", text: "new", isProtected: false))
        #expect(draft.validate().isEmpty)
        try draft.apply(to: &fixture.database, now: Base.now)
        #expect(Base.text(fixture.database.entry(fixture.entry), "token") == "0")
        #expect(Base.text(fixture.database.entry(fixture.entry), "Token") == "new")
    }

    @Test("A pair the file already has blocks no edit and is saved unchanged; only a key typed again is checked")
    func storedPair() throws {
        let sharp = "Stra\u{DF}e"
        var fixture = try Self.fixture(sharp, "Strasse", "Pa\u{DF}word")
        var draft = try #require(EntryDraft(editing: fixture.entry, in: fixture.database))
        #expect(draft.validate().isEmpty)
        draft.customFields[0].text = "edited"
        draft.password.text = "edited"
        draft.customFields.append(.init(key: "PIN", text: "1", isProtected: false))
        #expect(draft.validate().isEmpty)
        try draft.apply(to: &fixture.database, now: Base.now)
        let stored = try #require(fixture.database.entry(fixture.entry))
        #expect(stored.fields.suffix(4).map { Array($0.key.utf8) } == [sharp, "Strasse", "Pa\u{DF}word", "PIN"].map { Array($0.utf8) })
        #expect(stored.fields.suffix(4).map(\.value.text) == ["edited", "1", "2", "1"])

        draft = try #require(EntryDraft(editing: fixture.entry, in: fixture.database))
        draft.customFields[1].key = "Strasse 2"
        #expect(draft.validate().isEmpty)
        draft.customFields[1].key = "Stra\u{DF}e\u{200D}"
        #expect(draft.validate() == [.duplicateKey(draft.customFields[1].id)])
        draft.customFields[1].key = "Strasse"
        #expect(draft.validate().isEmpty)
    }

    @Test("A typed key KeePass takes as a standard one is reserved: KeePass would drop the password or the custom value")
    func equalToStandardKey() throws {
        for typed in ["Pa\u{DF}word", "Title\u{200D}", "\u{FEFF}URL"] {
            let (issues, id) = try Self.issues(typing: typed, nextTo: "PIN")
            #expect(issues == [.reservedKey(id)], "\(typed)")
        }
    }

    @Test("Spelling letters out never parts two canonically equal keys (Latin letters)")
    func canonicalEqualityKept() {
        // Latin-1 to Latin Extended-B, Latin Extended Additional: no other letter decomposes to a letter of the table.
        let latin = Array(0xC0...0x24F) + Array(0x1E00...0x1EFF) as [UInt32]
        let parted = latin.compactMap(Unicode.Scalar.init).filter { scalar in
            let key = String(scalar)
            let decomposed = key.decomposedStringWithCanonicalMapping
            return key == decomposed && EntryDraft.comparableKey(key) != EntryDraft.comparableKey(decomposed)
        }
        #expect(parted.isEmpty, "\(parted.map { String($0.value, radix: 16) })")
    }

    /// One line of `Fixtures/keepass-2.62-keys/pairs.tsv`.
    struct Pair: Sendable {
        let first: String
        let second: String
        /// The third column: "1", "2", or one number per order.
        let keepassFields: String
        let refused: Bool
    }

    static func measuredPairs() throws -> [Pair] {
        let url = try #require(Bundle.module.url(forResource: "Fixtures/keepass-2.62-keys/pairs", withExtension: "tsv"))
        return try String(contentsOf: url, encoding: .utf8).split(separator: "\n").filter { !$0.hasPrefix("#") }.map { line in
            let columns = line.split(separator: "\t", omittingEmptySubsequences: false)
            try #require(columns.count == 5 && ["refused", "accepted"].contains(columns[3]), "\(line)")
            return try Pair(first: text(columns[0]), second: text(columns[1]), keepassFields: String(columns[2]),
                            refused: columns[3] == "refused")
        }
    }

    static func text(_ points: Substring) throws -> String {
        var scalars = String.UnicodeScalarView()
        for point in points.split(separator: " ") {
            scalars.append(try #require(UInt32(point, radix: 16).flatMap(Unicode.Scalar.init)))
        }
        return String(scalars)
    }

    @Test("Each pair measured with KeePass 2.62 is refused or accepted as pairs.tsv says, in both orders")
    func measured() throws {
        let pairs = try Self.measuredPairs()
        #expect(pairs.filter { $0.refused && $0.keepassFields == "1" }.count > 70)
        #expect(pairs.filter { !$0.refused && $0.keepassFields == "2" }.count > 30)
        for pair in pairs {
            for (stored, typed) in [(pair.first, pair.second), (pair.second, pair.first)] {
                let (issues, id) = try Self.issues(typing: typed, nextTo: stored)
                let reserved = StandardField.keys.contains(typed) || StandardField.keys.contains(stored)
                let expected: [EntryDraftIssue] = !pair.refused ? [] : reserved ? [.reservedKey(id)] : [.duplicateKey(id)]
                let points = [stored, typed].map { $0.unicodeScalars.map { String($0.value, radix: 16) } }
                #expect(issues == expected, "\(points)")
            }
        }
    }
}
