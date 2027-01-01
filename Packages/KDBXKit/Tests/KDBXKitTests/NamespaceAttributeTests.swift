// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit
import Testing

/// #390: unknown attributes whose name is spelled in another way, on one side of a merge or by a save (KDBX-NOTES G42).
@Suite("Namespaces of unknown attributes")
struct NamespaceAttributeTests {
    typealias Base = NamespaceTests

    /// The entry with these attributes, `p`, `q` and `p1` being bound to `urn:u` around it.
    private static func entry(_ attributes: String) throws -> Database {
        try Base.vault(file: #"xmlns:p="urn:u" xmlns:q="urn:u" xmlns:p1="urn:u""#, entry: attributes)
    }

    @Test("A name is cut after its colon, whatever Unicode joins to the colon", arguments: ["\u{200C}", "\u{200D}"])
    func joiner(joiner: String) throws {
        #expect(XMLNamespace.split("p:\(joiner)a").local.utf8.elementsEqual("\(joiner)a".utf8))
        #expect(XMLNamespace.split("p:\(joiner)a").prefix == "p")
        #expect(XMLNamespace.declaredPrefix("xmlns:\(joiner)p")?.utf8.elementsEqual("\(joiner)p".utf8) == true)
        // The writer renames it, and the merge does not take it for the name without the joiner.
        let mine = try Base.vault(group: #"xmlns:p="urn:a""#, entry: "p:\(joiner)a=\"1\" p:a=\"2\"", inEntry: "<p:\(joiner)x/>")
        let theirs = try Base.vault(group: #"xmlns:p="urn:b""#, entry: "p:\(joiner)a=\"3\" p:a=\"4\"")
        let expected = ["{urn:a}\(joiner)a=1", "{urn:a}a=2", "{urn:b}\(joiner)a=3", "{urn:b}a=4", "{urn:a}\(joiner)x:"]
        for (label, names) in try Base.merges(mine, theirs, base: try Base.vault()) {
            let found = names.flatMap { $0.split(separator: " ") }.filter { $0 != "@Entry" }.map { Array($0.utf8) }
            #expect(Set(found) == Set(expected.map { Array($0.utf8) }), "\(label)")
        }
    }

    @Test("An attribute that gets another prefix never takes a name its tag already has", arguments: [
        // The new prefix is in force around the tag, and one or two of its names are taken.
        (#"p:a="1" p1:a="2""#, #"xmlns:p="urn:b" p:b="3""#, ["{urn:u}a=1", "{urn:u}a=2", "{urn:b}b=3"]),
        (#"p:a="1" p1:a="2" q:a="3" p:c="4""#, #"xmlns:p="urn:b" p:a="5" xmlns:p2="urn:c" p2:a="6""#,
         ["{urn:u}a=1", "{urn:u}a=2", "{urn:u}a=3", "{urn:u}c=4", "{urn:b}a=5", "{urn:c}a=6"])
    ])
    func renamed(mine: String, theirs: String, expected: [String]) throws {
        let (mine, theirs) = (try Self.entry(mine), try Self.entry(theirs))
        for (label, names) in try Base.merges(mine, theirs, base: try Self.entry("")) {
            #expect(Base.split(names) == expected.map { "@Entry " + $0 }.sorted(), "\(label)")
        }
    }

    @Test("Attributes that need the same new prefix share it")
    func shared() throws {
        let names = (0..<50).map { "a\($0)" }
        let mine = try Self.entry(names.map { "p:\($0)=\"m\"" }.joined(separator: " "))
        let merged = try mine.mergePlan(with: Self.entry(#"xmlns:p="urn:b" p:a0="t""#), base: nil)
            .merged(recycleBinName: "", now: MergeFixture.now).database
        var scope = XMLNamespaceScope()
        let entry = try #require(merged.firstEntry(MergeFixture.id(11)))
        #expect(scope.enter(entry.unknown.attributes, needs: []).added <= 2)
    }

    @Test("A value changed on one side is followed when the other only spells the prefix in another way", arguments: [
        // Base, the side that keeps the value, the side that changes it, the result.
        (#"p:a="1""#, #"q:a="1""#, #"p:a="2""#, ["{urn:u}a=2"]),
        (#"p:a="1""#, #"p:a="1""#, #"q:a="2""#, ["{urn:u}a=2"]),
        (#"p:a="1" p:b="1""#, #"q:a="1" q:b="1""#, #"p:b="1""#, ["{urn:u}b=1"]),
        ("p:a=\"\u{E9}\"", "q:a=\"\u{E9}\"", "p:a=\"e\u{301}\"", ["{urn:u}a=e\u{301}"])
    ])
    func respelled(base: String, kept: String, changed: String, expected: [String]) throws {
        let (base, kept, changed) = (try Self.entry(base), try Self.entry(kept), try Self.entry(changed))
        for (mine, theirs) in [(kept, changed), (changed, kept)] {
            let merged = try mine.mergePlan(with: theirs, base: base).merged(recycleBinName: "", now: MergeFixture.now).database
            let names = Base.split(try Base.saved(merged))
            #expect(names.map { Array($0.utf8) } == expected.map { Array(("@Entry " + $0).utf8) })
        }
    }
}
