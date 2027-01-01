// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit
import Testing

/// #390: size and cost limits of the namespace declarations a save adds (KDBX-NOTES G42).
@Suite("Namespace declarations: limits")
struct NamespaceLimitTests {
    typealias Fixture = MergeFixture

    /// `count` attributes `a0`, `a1`…
    static func attributes(_ count: Int) -> String { (0..<count).map { "a\($0)=\"\"" }.joined(separator: " ") }

    @Test("A tag with as many attributes as it may have still takes the declarations it needs", arguments: [
        (64, "", "<p:x>1</p:x>"), (63, #"p:z="1""#, "<p:x>1</p:x>"),
        (0, "", "<x \(attributes(64))/>"), (0, "", "<x \(attributes(63)) p:z=\"1\"/>")
    ])
    func fullTag(count: Int, attribute: String, content: String) throws {
        let entry = Self.attributes(count) + " " + attribute
        let start = try NamespaceTests.vault(group: #"xmlns="urn:d" xmlns:p="urn:p""#, entry: entry, inEntry: content)
        var moved = start
        try moved.moveEntry(11, to: 2, at: 5)
        #expect(try NamespaceTests.saved(moved) == NamespaceTests.saved(start))
    }

    // MARK: Size and cost limits

    static let long = "urn:" + String(repeating: "a", count: 20_000)

    private static func isLimit(_ error: any Error) -> Bool {
        if case .xml(.namespaceLimitExceeded)? = error as? KDBXSaveError { return true }
        return false
    }

    @Test("A long address is written once for all the elements of an entry that use its prefix, whatever the attributes of the entry")
    func longPrefix() throws {
        let start = try NamespaceTests.vault(group: "xmlns:p=\"\(Self.long)\"", entry: Self.attributes(64),
                                   inEntry: String(repeating: "<p:x/>", count: 2_000))
        var moved = start
        try moved.moveEntry(11, to: 2, at: 5)
        #expect(try NamespaceTests.xml(moved).count < NamespaceTests.xml(start).count + 2 * Self.long.utf8.count)
        #expect(try NamespaceTests.saved(moved) == NamespaceTests.saved(start))
    }

    @Test("Declarations that must be repeated: written for the content a plugin leaves, refused early beyond the limit")
    func repeatedDeclarations() throws {
        func moved(_ address: String, _ count: Int) throws -> (before: Database, after: Database) {
            let start = try NamespaceTests.vault(group: "xmlns=\"\(address)\"", inEntry: String(repeating: "<x/>", count: count))
            var moved = start
            try moved.moveEntry(11, to: 2, at: 5)
            return (start, moved)
        }
        let ordinary = try moved("https://example.org/schemas/plugin/2026", 5_000)
        #expect(try NamespaceTests.saved(ordinary.after) == NamespaceTests.saved(ordinary.before))
        let long = try moved(Self.long, 2_000)
        #expect { try NamespaceTests.xml(long.after) } throws: { Self.isLimit($0) }
        // The entry itself is untouched: put back, it is saved.
        var back = long.after
        try back.moveEntry(11, to: 1, at: 6)
        #expect(try NamespaceTests.saved(back) == NamespaceTests.saved(long.before))
        // The same by an import, and by a merge that takes the move.
        var vault = try NamespaceTests.vault()
        _ = try vault.importEntries(from: long.before, options: .init(destination: .rootFlat), now: Fixture.now)
        #expect { try NamespaceTests.xml(vault) } throws: { Self.isLimit($0) }
        let merged = try MergeRun(from: long.before, theirs: { try $0.moveEntry(11, to: 2, at: 5) }).database()
        #expect { try NamespaceTests.xml(merged) } throws: { Self.isLimit($0) }
    }

    @Test("A tag has room for 128 declarations beside its attributes; one more is refused by the save, not by its read-back")
    func declarationsOfOneTag() throws {
        func moved(_ own: Int) throws -> Database {
            let declarations = (0..<own).map { "xmlns:q\($0)=\"urn:q\"" }.joined(separator: " ")
            var database = try NamespaceTests.vault(
                group: #"xmlns:p="urn:p""#, entry: declarations.replacingOccurrences(of: "urn:q", with: "urn:e"),
                other: #"xmlns:p="urn:other""#,
                inEntry: "<p:x \(declarations) \(Self.attributes(64))/>")
            try database.moveEntry(11, to: 2, at: 5)
            return database
        }
        #expect(try NamespaceTests.saved(moved(127)).count == 1)
        #expect { try NamespaceTests.xml(moved(128)) } throws: { Self.isLimit($0) }
    }

    @Test("Elements that share a declaration share one fingerprint of its address, which is what a merge compares")
    func fingerprint() throws {
        let content = String(repeating: "<p:x/>", count: 4_000)
        let mine = try NamespaceTests.vault(group: "xmlns:p=\"\(Self.long)\"", inEntry: content)
        let theirs = try NamespaceTests.vault(group: "xmlns:p=\"\(Self.long)b\"", inEntry: content)
        let names = try #require(mine.firstEntry(Fixture.id(11))).unknown.elements.flatMap(\.namespaces).map(\.name)
        #expect(names.count == 4_000 && names.allSatisfy { $0.fingerprint == PlatformCrypto.sha256(Array(Self.long.utf8)) })
        let same = try mine.mergePlan(with: mine, base: nil).merged(recycleBinName: "", now: Fixture.now).database
        let both = try mine.mergePlan(with: theirs, base: nil).merged(recycleBinName: "", now: Fixture.now).database
        #expect(same.firstEntry(Fixture.id(11))?.unknown.elements.count == 4_000)
        #expect(both.firstEntry(Fixture.id(11))?.unknown.elements.count == 8_000)
    }
}
