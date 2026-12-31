// SPDX-License-Identifier: MPL-2.0
import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif
@testable import KDBXKit
import Testing

/// What a saved document says once every name is resolved (Namespaces in XML 1.0), by code of its own: the engine's
/// resolution is what is tested. The model's elements all start with a capital letter and the tests' plugin data does not.
final class NamespaceOracle: NSObject, XMLParserDelegate {
    private var scopes = [["xml": "http://www.w3.org/XML/1998/namespace"]]
    private var texts: [String] = []
    private var found: [String] = []
    private(set) var undeclared: [String] = []

    /// Each unknown element with its attributes and its text, each prefixed attribute of a known element, sorted.
    static func names(_ xml: [UInt8]) -> [String] { read(xml).found.sorted() }

    static func read(_ xml: [UInt8]) -> NamespaceOracle {
        let oracle = NamespaceOracle(), parser = XMLParser(stream: InputStream(data: Data(xml)))
        parser.shouldProcessNamespaces = false
        parser.delegate = oracle
        _ = parser.parse()
        return oracle
    }

    private func resolve(_ name: String, isAttribute: Bool) -> String {
        guard let colon = name.firstIndex(of: ":") else { return (isAttribute ? "" : "{" + (scopes.last?[""] ?? "") + "}") + name }
        let prefix = String(name[..<colon])
        guard let address = scopes.last?[prefix] else {
            undeclared.append(name)
            return "{?}" + name
        }
        return "{" + address + "}" + name[name.index(after: colon)...]
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                attributes: [String: String]) {
        var scope = scopes.last ?? [:]
        for (key, value) in attributes {
            if key == "xmlns" { scope[""] = value }
            if key.hasPrefix("xmlns:") { scope[String(key.dropFirst(6))] = value }
        }
        scopes.append(scope)
        let isKnown = !name.contains(":") && name.first?.isUppercase == true
        let own = attributes.filter { !$0.key.hasPrefix("xmlns") && (!isKnown || $0.key.contains(":")) }
            .map { resolve($0.key, isAttribute: true) + "=" + $0.value }.sorted()
        texts.append(isKnown ? (own.isEmpty ? "" : "@" + name + " " + own.joined(separator: " "))
            : ([resolve(name, isAttribute: false)] + own).joined(separator: " ") + ":")
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard let last = texts.last, !last.isEmpty, !last.hasPrefix("@") else { return }
        texts[texts.count - 1] += string
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        scopes.removeLast()
        if let text = texts.popLast(), !text.isEmpty { found.append(text) }
    }
}

/// #390: unknown XML keeps the namespace it was read with, wherever its object goes, and a saved vault never uses a prefix
/// that nothing declares (Namespaces in XML 1.0 §5, KDBX-NOTES G42).
@Suite("Namespaces of unknown XML")
struct NamespaceTests {
    typealias Fixture = MergeFixture

    private static func uuid(_ number: Int) -> String { DatabaseXMLWriter.uuid(Fixture.id(number)) ?? "" }

    /// Root(0) with G(1) that holds E(11), and H(2). `file`, `group`, `entry`, `other`: attributes of the start tags of the
    /// document, G, E and H. `inGroup`, `inEntry`: more content of G and E.
    static func vault(
        file: String = "", group: String = "", entry: String = "", other: String = "", inGroup: String = "", inEntry: String = ""
    ) throws -> Database {
        let xml = "<KeePassFile \(file)><Meta/><Root><Group><UUID>\(uuid(0))</UUID><Group \(group)><UUID>\(uuid(1))</UUID>\(inGroup)"
            + "<Entry \(entry)><UUID>\(uuid(11))</UUID>\(inEntry)</Entry></Group><Group \(other)><UUID>\(uuid(2))</UUID></Group>"
            + "</Group></Root></KeePassFile>"
        var database = Database(formatVersion: .init(major: 4, minor: 0), document: try DatabaseXMLReaderTests.read(xml), binaries: [])
        database.saveSettings = try KDBXSaveTests.settings()
        return database
    }

    /// The XML of `database` as a save writes it, the read-back included.
    static func xml(_ database: Database) throws -> [UInt8] {
        let data = try KDBXDatabase.save(database, key: KDBXSaveTests.key(), options: .tests())
        let payload = try KDBXFile.decryptPayload(from: data, key: KDBXSaveTests.key(), options: .tests())
        return Array(payload.bytes[try payload.innerHeader().xmlOffset...])
    }

    static func text(_ database: Database) throws -> String {
        try #require(String(bytes: xml(database), encoding: .utf8))
    }

    /// The resolved unknown content of the saved vault; every prefix is declared.
    static func saved(_ database: Database, _ comment: Comment? = nil) throws -> [String] {
        let xml = try xml(database)
        #expect(NamespaceOracle.read(xml).undeclared.isEmpty, comment)
        // Opened again and saved again: the same bytes of content.
        let again = try self.xml(KDBXDatabase.reopened(database, key: KDBXSaveTests.key()))
        #expect(NamespaceOracle.names(again) == NamespaceOracle.names(xml), comment)
        return NamespaceOracle.names(xml)
    }

    static let time = #"<Times p:a="1"><p:x>t</p:x></Times>"#
    static let field = #"<String p:a="1"><Key p:b="2">k</Key><Value p:c="3">v</Value><p:x>f</p:x></String>"#

    /// Content of E that uses `p`, or the default namespace, of G.
    static let contents = [
        "<p:x>1</p:x>", #"<x p:a="1">1</x>"#, "<w><v><p:x>1</p:x></v></w>", #"<w><v p:a="1"/></w>"#, time, field,
        #"<UUID2 p:a="1"/><Tags p:a="1"/>"#, #"<CustomData p:a="1"><p:x/><Item p:a="2"><Key>k</Key><Value/></Item></CustomData>"#,
        #"<AutoType><p:x/><Association p:a="1"><Window/><KeystrokeSequence/></Association></AutoType>"#,
        "<History p:a=\"1\"><p:x/><Entry p:b=\"2\"><UUID>\(uuid(11))</UUID>\(field)</Entry></History>",
        // Declared inside, again or for good: not the group's.
        #"<p:x><p:x xmlns:p="urn:inner"><p:y>1</p:y></p:x><p:z>2</p:z></p:x>"#, #"<x xmlns:q="urn:q"><q:y p:a="1" q:a="2"/></x>"#,
        // No prefix at all, and a leaf that turns out to have children.
        "<x>1</x>", "<x>1<y>2</y><p:z/></x>", #"<x xmlns=""><y/></x>"#, #"<x xml:space="preserve"> </x>"#
    ]

    // MARK: Moves

    @Test("An entry that moves keeps the namespace of all its unknown content", arguments: contents,
          ["", #"xmlns:p="urn:other""#, #"xmlns:p="urn:p""#, #"xmlns="urn:default""#, #"xmlns:q="urn:p" q:own="1""#])
    func moveEntry(content: String, other: String) throws {
        for group in [#"xmlns:p="urn:p""#, #"xmlns:p="urn:p" xmlns="urn:d""#] {
            let start = try Self.vault(group: group, other: other, inEntry: content)
            var moved = start
            try moved.moveEntry(11, to: 2, at: 5)
            #expect(try Self.saved(moved) == Self.saved(start))
            // And back.
            try moved.moveEntry(11, to: 1, at: 6)
            #expect(try Self.saved(moved) == Self.saved(start))
        }
    }

    @Test("The attributes of the entry itself, with the prefix it declares or not", arguments: [
        #"p:a="1""#, #"p:a="1" xmlns:p="urn:own""#, #"p:a="1" xmlns:q="urn:q" q:a="2""#
    ])
    func entryAttributes(entry: String) throws {
        let start = try Self.vault(group: #"xmlns:p="urn:p""#, entry: entry, other: #"xmlns:p="urn:other""#, inEntry: "<p:x/>")
        var moved = start
        try moved.moveEntry(11, to: 2, at: 5)
        #expect(try Self.saved(moved) == Self.saved(start))
    }

    @Test("A group that moves takes what it and its entries use; the group it leaves keeps its declaration")
    func moveGroup() throws {
        let inner = "<Group p:a=\"1\"><UUID>\(Self.uuid(3))</UUID><p:x>g</p:x>"
            + "<Entry><UUID>\(Self.uuid(13))</UUID><p:x>e</p:x></Entry></Group>"
        let start = try Self.vault(group: #"xmlns:p="urn:p""#, other: #"xmlns:p="urn:other""#, inGroup: inner)
        var moved = start
        try moved.moveGroup(3, to: 2, at: 5)
        #expect(try Self.saved(moved) == Self.saved(start))
        #expect(moved.root.groups[0].unknown.attributes.map(\.name) == ["xmlns:p"])
        // One declaration for the group is enough for its entry.
        #expect(try Self.text(moved).components(separatedBy: "xmlns:p=\"urn:p\"").count - 1 == 2)
    }

    @Test("Two addresses that Unicode takes as the same are two namespaces")
    func bytes() throws {
        let start = try Self.vault(group: "xmlns:p=\"urn:\u{E9}\"", other: "xmlns:p=\"urn:e\u{301}\"", inEntry: "<p:x/>")
        var moved = start
        try moved.moveEntry(11, to: 2, at: 5)
        #expect(try Self.saved(moved).map { Array($0.utf8) } == [Array("{urn:\u{E9}}x:".utf8)])
    }

    // MARK: What does not change

    @Test("A vault where nothing moved gets no declaration, wherever its own are")
    func unchanged() throws {
        for content in Self.contents {
            let start = try Self.vault(file: #"xmlns:q="urn:q" xmlns="urn:d""#, group: #"xmlns:p="urn:p""#, inEntry: content)
            let count = content.components(separatedBy: "xmlns").count - 1 + 3
            #expect(try Self.text(start).components(separatedBy: "xmlns").count - 1 == count, "\(content)")
        }
    }

    @Test("As much unknown content as a vault may hold is saved after a move: one declaration for all of it")
    func many() throws {
        let start = try Self.vault(group: #"xmlns:p="urn:p""#, other: #"xmlns:p="urn:other""#,
                                   inEntry: String(repeating: "<p:x/>", count: 12_000))
        var moved = start
        try moved.moveEntry(11, to: 2, at: 5)
        #expect(try Self.saved(moved) == Array(repeating: "{urn:p}x:", count: 12_000))
    }

    // MARK: Import

    @Test("An entry imported into another vault keeps its namespaces")
    func importing() throws {
        for content in Self.contents {
            let source = try Self.vault(file: #"xmlns:p="urn:p""#, inEntry: content)
            var target = Fixture.database(Fixture.group(50, "Other"))
            target.saveSettings = try KDBXSaveTests.settings()
            target.root.groups = [Fixture.group(51, "Used")]
            target.unknown = try Self.vault(file: #"xmlns:p="urn:other" xmlns="urn:d""#).unknown
            for destination in [ImportDestination.rootFlat, .dedicatedGroup(name: "I"), .group(Fixture.id(51))] {
                var vault = target
                _ = try vault.importEntries(from: source, options: .init(destination: destination), now: Fixture.now)
                #expect(try Self.saved(vault) == Self.saved(source), "\(content)")
            }
        }
    }

    // MARK: Prefix that nothing declares

    @Test("A vault that uses a prefix nothing declares opens, is saved with a declaration, and then stays as it is")
    func undeclared() throws {
        let start = try Self.vault(entry: #"p:a="1""#, inEntry: #"<p:x q:b="2"><p:y>3</p:y></p:x>"# + Self.time)
        let address = { XMLNamespace.placeholder(for: $0) }
        let (first, second) = (address("p"), address("q"))
        #expect(first != second)
        let expected = ["@Entry {\(first)}a=1", "@Times {\(first)}a=1", "{\(first)}x:t", "{\(first)}x {\(second)}b=2:", "{\(first)}y:3"]
        #expect(try Self.saved(start) == expected.sorted())
        var moved = start
        try moved.moveEntry(11, to: 2, at: 5)
        #expect(try Self.saved(moved) == expected.sorted())
        // Names are as they were.
        let entry = try #require(try KDBXDatabase.reopened(moved, key: KDBXSaveTests.key()).firstEntry(Fixture.id(11)))
        #expect(entry.unknown.elements.map(\.fragment.name) == ["p:x"])
        #expect(entry.unknown.attributes.map(\.name).contains("p:a"))
    }

    @Test("A prefix declared with no address, which the specification forbids, is a prefix that nothing declares")
    func emptyAddress() throws {
        let start = try Self.vault(group: #"xmlns:p="""#, inEntry: "<p:x/>")
        #expect(try Self.saved(start) == ["{\(XMLNamespace.placeholder(for: "p"))}x:"])
    }

    @Test("The check of a save refuses a prefix that nothing declares by itself, wherever it is", arguments: [
        "<p:x/>", #"<x p:a="1"/>"#, "<w><p:x/></w>", #"<Tags p:a="1"/>"#, #"<w><x xmlns:p="urn:p"/><p:x/></w>"#, "<w>1<p:x/></w>",
        #"<Times p:a="1"/>"#, #"<CustomData p:a="1"/>"#
    ])
    func check(content: String) throws {
        func read(_ content: String) throws -> DatabaseXMLReader.Document {
            let xml = DatabaseXMLReaderTests.document(group: DatabaseXMLReaderTests.entry(content))
            return try DatabaseXMLReader.read(
                Array(xml.utf8)[...], configuration: .init(refusesUndeclaredPrefixes: true, options: .tests()))
        }
        #expect {
            try read(content)
        } throws: { error in
            if case .xml(.malformed)? = error as? KDBXError { return true }
            return false
        }
        _ = try read(content.replacingOccurrences(of: "p:", with: "xml:").replacingOccurrences(of: "xmlns:xml:", with: "xmlns:p"))
    }

    @Test("A model built by hand with such a prefix is refused by the save, on every platform")
    func byHand() throws {
        var database = try Self.vault()
        database.root.unknown = MergeUnknownTests.unknown(["p:x"])
        #expect {
            try KDBXDatabase.save(database, key: KDBXSaveTests.key(), options: .tests())
        } throws: { error in
            if case .verification(.xml(.malformed))? = error as? KDBXSaveError { return true }
            return false
        }
    }
}

// MARK: Merge

extension NamespaceTests {
    /// The merge of two vaults, both ways, with and without the base: what each saved result says.
    static func merges(_ mine: Database, _ theirs: Database, base: Database) throws -> [(name: String, names: [String])] {
        try [("mine", mine, theirs), ("theirs", theirs, mine)].flatMap { name, mine, theirs in
            try [base, nil].map { base in
                let label = name + (base == nil ? "" : ", base")
                let merged = try mine.mergePlan(with: theirs, base: base).merged(recycleBinName: "", now: Fixture.now).database
                let names = try saved(merged, "\(label)")
                // Merged again with the other side, from the file: nothing comes twice.
                let read = try KDBXDatabase.reopened(merged, key: KDBXSaveTests.key())
                let twice = try read.mergePlan(with: theirs, base: theirs).merged(recycleBinName: "", now: Fixture.now).database
                #expect(try saved(twice) == names, "\(label), twice")
                return (label, names)
            }
        }
    }

    @Test("One prefix, two addresses, on the same object: each element and each attribute keeps its own")
    func twoAddresses() throws {
        func side(_ name: String, _ address: String) throws -> Database {
            try Self.vault(group: "xmlns:p=\"\(address)\" p:a=\"\(name)\"",
                           inGroup: "<p:x>\(name)</p:x><w p:a=\"\(name)\"/><CustomData p:a=\"\(name)\"><p:x>\(name)</p:x></CustomData>",
                           inEntry: "<Tags p:a=\"\(name)\"/><p:y>\(name)</p:y>")
        }
        let (mine, theirs, base) = (try side("m", "urn:a"), try side("t", "urn:b"), try Self.vault())
        let both = try (Self.saved(mine) + Self.saved(theirs)).sorted()
        // An attribute of a known element is one with the same name in the same namespace: these are two.
        for (label, names) in try Self.merges(mine, theirs, base: base) {
            #expect(Self.split(names) == Self.split(both), "\(label)")
        }
    }

    /// Attributes of one known element one by one: two sides' are on one tag after a merge.
    static func split(_ names: [String]) -> [String] {
        names.flatMap { name -> [String] in
            guard name.hasPrefix("@") else { return [name] }
            let parts = name.split(separator: " ")
            return parts.dropFirst().map { parts[0] + " " + $0 }
        }.sorted()
    }

    @Test("The declaration changed on one side since the base: what the other side added keeps its namespace")
    func changedDeclaration() throws {
        let base = try Self.vault(group: #"xmlns:p="urn:a""#, inGroup: "<p:x>0</p:x>")
        let mine = try Self.vault(group: #"xmlns:p="urn:a""#, inGroup: "<p:x>0</p:x><p:y>1</p:y>", inEntry: "<p:z/>")
        let theirs = try Self.vault(group: #"xmlns:p="urn:b""#, inGroup: "<p:x>0</p:x>")
        let kept = ["{urn:a}y:1", "{urn:a}z:", "{urn:b}x:0"]
        for (label, names) in try Self.merges(mine, theirs, base: base) {
            #expect(names == (label.hasSuffix("base") ? kept : ["{urn:a}x:0"] + kept).sorted(), "\(label)")
        }
    }

    @Test("The same content under two prefixes, or declared in another place, is one attribute, and comes once as an element")
    func sameNamespace() throws {
        let mine = try Self.vault(group: #"xmlns:p="urn:a" p:a="1""#, inGroup: "<p:x/>")
        let theirs = try Self.vault(group: #"xmlns:q="urn:a" q:a="1""#, inGroup: #"<p:x xmlns:p="urn:a"/>"#)
        for (label, names) in try Self.merges(mine, theirs, base: try Self.vault()) {
            #expect(names == ["@Group {urn:a}a=1", "{urn:a}x:"], "\(label)")
        }
    }

    @Test("Two attributes of one tag with the same name in the same namespace, which the specification forbids: none is dropped")
    func sameNameTwice() throws {
        let start = try Self.vault(entry: #"xmlns:a="urn:1" xmlns:b="urn:1" a:k="1" b:k="2""#)
        for (label, names) in try Self.merges(start, start, base: start) {
            #expect(names == ["@Entry {urn:1}k=1 {urn:1}k=2"], "\(label)")
        }
        let other = try Self.vault(entry: #"xmlns:c="urn:1" c:k="3""#)
        for (label, names) in try Self.merges(start, other, base: Self.vault()) {
            #expect(names == ["@Entry {urn:1}k=1 {urn:1}k=2 {urn:1}k=3"], "\(label)")
        }
    }

    @Test("A move that a merge takes")
    func mergedMove() throws {
        for content in Self.contents {
            let start = try Self.vault(group: #"xmlns:p="urn:p""#, other: #"xmlns:p="urn:other""#, inEntry: content)
            var moved = start
            try moved.moveEntry(11, to: 2, at: 5)
            for (label, names) in try Self.merges(start, moved, base: start) {
                #expect(try names == Self.saved(start), "\(content), \(label)")
            }
        }
    }

    @Test("Unknown content as deep as a file may be, moved, merged and saved: no recursion of ours on a 512 KiB stack")
    func deep() throws {
        let depth = 4_000
        var start = try Self.vault(group: #"xmlns:p="urn:p""#, other: #"xmlns="urn:d""#)
        // Built by hand, as the reader would: libxml2 on Apple platforms stops at 256 levels.
        var fragment = XMLFragment(name: "p:x", attributes: [], content: [])
        for _ in 0..<depth { fragment = XMLFragment(name: "w", attributes: [], content: [.element(fragment)]) }
        start.root.groups[0].entries[0].unknown.elements = [UnknownXMLElement(
            container: "", position: 0, fragment: fragment, namespaces: [XMLNamespace(prefix: "p", name: .init("urn:p"))])]
        let box = NamespaceBox(start)
        let count = try KDBXSaveTests.onSmallStack { () -> Int in
            var moved = box.databases[0]
            try moved.moveEntry(11, to: 2, at: 5)
            let merged = try box.databases[0].mergePlan(with: moved, base: nil).merged(recycleBinName: "", now: Fixture.now).database
            box.databases += [moved, merged]
            // Not in a `#require`: it describes the value it is given, with recursion.
            return merged.firstEntry(Fixture.id(11))?.unknown.elements.count ?? 0
        }
        #expect(count == 1)
        let bytes = try KDBXDatabase.onDeepStack(depth: 4_096) { () throws(KDBXSaveError) in
            do {
                return try DatabaseXMLWriter.write(box.databases[2], stream: DatabaseXMLReaderTests.stream())
            } catch {
                throw .backendFailure
            }
        }
        let text = try #require(String(bytes: bytes, encoding: .utf8))
        // H has a default namespace, G not: the content that had none says so.
        #expect(text.contains(#"<w xmlns="">"#) && text.components(separatedBy: #"xmlns:p="urn:p""#).count - 1 == 2)
    }
}

/// Deep values, freed on the thread of the test (their release recurses).
private final class NamespaceBox: @unchecked Sendable {
    var databases: [Database]
    init(_ database: Database) { databases = [database] }
}
