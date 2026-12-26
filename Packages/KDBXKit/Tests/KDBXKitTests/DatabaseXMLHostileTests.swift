// SPDX-License-Identifier: MPL-2.0
import Foundation
import Synchronization
import Testing
@testable import KDBXKit

/// Hostile and malformed XML documents: typed errors with the element path, never a hang or a crash (AGENTS.md §3.6,
/// lesson K1). Each guard is proven by what it gives (the error, its path, the work done before it), never by the time it
/// took: that measures the machine (#157). The suite's time limit is only there to name a test that hangs.
@Suite("Database XML reader: hostile input", .timeLimit(.minutes(10)))
struct DatabaseXMLHostileTests {
    typealias Reader = DatabaseXMLReaderTests

    static func error(_ xml: String, options: KDBXOpenOptions = .tests()) -> KDBXError? {
        Reader.error(xml, options: options)
    }

    /// What the pre-scan alone says of `xml`: a refusal here means that libxml2 never saw the document.
    static func preScan(_ xml: String) -> XMLPreScan.Problem? {
        Array(xml.utf8).withUnsafeBufferPointer { XMLPreScan.check($0, shouldCancel: { false }) }
    }

    static let minimal = Reader.document()

    @Test("A document type declaration is refused before parsing: plain, after the declaration and a comment, with a BOM")
    func doctype() {
        let body = Self.minimal
        for prolog in ["<!DOCTYPE KeePassFile>", "<?xml version=\"1.0\"?>\n<!-- c -->\n<!DOCTYPE KeePassFile []>",
                       "\u{FEFF}<!DOCTYPE KeePassFile>"] {
            #expect(Self.error(prolog + body) == .xml(.doctypeNotAllowed), "\(prolog)")
        }
        // A comment that mentions a DOCTYPE is not one.
        #expect(Self.error("<!-- <!DOCTYPE x> -->" + body) == nil)
    }

    @Test("Billion laughs and external entities: refused, no expansion, no file read")
    func entities() {
        var laughs = "<?xml version=\"1.0\"?><!DOCTYPE KeePassFile [<!ENTITY l0 \"ha\">"
        for level in 1...10 {
            laughs += "<!ENTITY l\(level) \"" + String(repeating: "&l\(level - 1);", count: 10) + "\">"
        }
        laughs += "]>" + Self.minimal.replacingOccurrences(of: "<Meta>", with: "<Meta><Generator>&l10;</Generator>")
        #expect(Self.error(laughs) == .xml(.doctypeNotAllowed))
        // Asked of the pre-scan too: the reader's entity callbacks, its second line of defence, throw the same error where
        // the parser calls them (not seen on Linux). The refusal must come before libxml2.
        #expect(Self.preScan(laughs) == .doctype)
        let external = "<!DOCTYPE KeePassFile [<!ENTITY x SYSTEM \"file:///etc/passwd\">]>"
            + Self.minimal.replacingOccurrences(of: "<Meta>", with: "<Meta><Generator>&x;</Generator>")
        #expect(Self.error(external) == .xml(.doctypeNotAllowed))
        #expect(Self.preScan(external) == .doctype)
        // Without a DTD, an entity reference is undefined: refused before parsing (only the five predefined ones pass).
        let undefined = Self.minimal.replacingOccurrences(of: "<Meta>", with: "<Meta><Generator>&x;</Generator>")
        let offset = Array(undefined.utf8).firstIndex(of: UInt8(ascii: "&")) ?? -1
        #expect(Self.error(undefined) == .xml(.markupNotAllowed(offset: offset)))
    }

    @Test("Nesting deeper than the limit: typed error with the path, default 256 and a custom limit")
    func deepNesting() {
        let depth = 5_000
        let deep = String(repeating: "<a>", count: depth) + String(repeating: "</a>", count: depth)
        let xml = Self.minimal.replacingOccurrences(of: "<Meta>", with: "<Meta>\(deep)")
        guard case .xml(.depthLimitExceeded(let path)) = Self.error(xml) else {
            Issue.record("deep nesting not refused by the depth limit")
            return
        }
        #expect(path.split(separator: "/").count == 257)
        guard case .xml(.depthLimitExceeded(let custom)) = Self.error(xml, options: KDBXOpenOptions.tests(maximumXMLDepth: 10)) else {
            Issue.record("custom depth limit ignored")
            return
        }
        #expect(custom == "KeePassFile/Meta/" + Array(repeating: "a", count: 9).joined(separator: "/"))
    }

    static func withName(length: Int) -> String {
        Self.minimal.replacingOccurrences(of: "<Meta>", with: "<Meta><DatabaseName>\(String(repeating: "y", count: length))</DatabaseName>")
    }

    @Test("Text longer than the limit: typed error with the path")
    func textLimit() {
        #expect(Self.error(Self.withName(length: 2_000), options: KDBXOpenOptions.tests(maximumXMLTextBytes: 1_024))
            == .xml(.textLimitExceeded(path: "KeePassFile/Meta/DatabaseName")))
    }

    /// With the `InputStream` feed, text has no size limit of its own (16 and 32 MiB parse); libxml2 still refuses an
    /// attribute value above XML_MAX_TEXT_LENGTH (10 000 000 bytes), which Foundation's `XMLParser` cannot lift
    /// (XML_PARSE_HUGE): a typed error, never a hang (Linux, libxml2 2.9.14; #70, KDBX-NOTES G4).
    @Test("Huge text parses (16 MiB); a 12 MB attribute is refused, typed")
    func hugeText() throws {
        #expect(try Reader.read(Self.withName(length: 16 << 20)).meta.databaseName.utf8.count == 16 << 20)
        let attribute = Self.minimal.replacingOccurrences(
            of: "<Meta>", with: "<Meta><X a=\"" + String(repeating: "y", count: 12_000_000) + "\"/>")
        guard case .xml(.malformed) = Self.error(attribute) else {
            Issue.record("a 12 MB attribute was not refused as malformed")
            return
        }
    }

    @Test("More elements than the limit: typed error")
    func elementLimit() {
        let many = String(repeating: "<x/>", count: 100)
        let xml = Self.minimal.replacingOccurrences(of: "<Meta>", with: "<Meta>\(many)")
        #expect(Self.error(xml, options: KDBXOpenOptions.tests(maximumXMLElements: 50))
            == .xml(.elementLimitExceeded(path: "KeePassFile/Meta/x")))
    }

    @Test("4 000 000 unknown `<a/>` (16 MB of XML, a few KB once compressed) are refused by the unknown budget, where the reader stops (K1)")
    func unknownFlood() {
        let flood = Self.minimal.replacingOccurrences(of: "<Meta>", with: "<Meta>" + String(repeating: "<a/>", count: 4_000_000))
        let asked = Atomic<Int>(0)
        let options = KDBXOpenOptions.tests(shouldCancel: {
            asked.add(1, ordering: .relaxed)
            return false
        })
        guard case .xml(.unknownContentLimitExceeded(let path)) = Self.error(flood, options: options) else {
            Issue.record("the flood was not refused by the unknown-content budget")
            return
        }
        #expect(path == "KeePassFile/Meta/a")
        // A budget enforced late gives the same error and path. The calls to `shouldCancel` count the work done: one
        // every 8 MiB in the pre-scan, one every 4 096 elements in the parse. The reader stops at the first `<a/>`
        // above the budget, after `KeePassFile` and `Meta`: about 510 000 elements, not 4 000 000. It does not count what
        // libxml2 still scans after `abortParsing()`.
        let length = flood.utf8.count
        let elements = 2 + DatabaseXMLReader.Limits(.tests(), xmlLength: length).unknownItems + 1
        #expect(asked.load(ordering: .relaxed) == length / (8 << 20) + elements / 4_096)
    }

    @Test("Unknown budget: items (elements and attributes) and bytes, defaults derived from the XML length")
    func unknownBudget() {
        let elements = Self.minimal.replacingOccurrences(of: "<Meta>", with: "<Meta>" + String(repeating: "<a/>", count: 20))
        #expect(Self.error(elements, options: KDBXOpenOptions.tests(maximumUnknownXMLItems: 10))
            == .xml(.unknownContentLimitExceeded(path: "KeePassFile/Meta/a")))
        let attributes = Self.minimal.replacingOccurrences(of: "<Meta>", with: "<Meta><Generator a=\"1\" b=\"2\" c=\"3\">G</Generator>")
        #expect(Self.error(attributes, options: KDBXOpenOptions.tests(maximumUnknownXMLItems: 2))
            == .xml(.unknownContentLimitExceeded(path: "KeePassFile/Meta/Generator")))
        let text = Self.minimal.replacingOccurrences(of: "<Meta>", with: "<Meta><X>" + String(repeating: "t", count: 100) + "</X>")
        #expect(Self.error(text, options: KDBXOpenOptions.tests(maximumUnknownXMLBytes: 50))
            == .xml(.unknownContentLimitExceeded(path: "KeePassFile/Meta/X")))
        #expect(Self.error(text, options: KDBXOpenOptions.tests(maximumUnknownXMLBytes: 200)) == nil)
        let limits = DatabaseXMLReader.Limits(.tests(), xmlLength: 6_000_000)
        #expect(limits.elements == 1_004_096 && limits.textBytes == 6_000_000)
        #expect(limits.unknownItems == 197_500 && limits.unknownBytes == (1 << 20) + 3_000_000)
    }

    @Test("Default element limit: the XML length / 6 + 4 096 (every KeePass element takes at least 6 bytes)")
    func derivedElementLimit() {
        let known = Self.minimal.replacingOccurrences(of: "<Meta>", with: "<Meta>" + String(repeating: "<Color/>", count: 3))
        // The duplicate is refused only if the element limit lets the parse reach it.
        #expect(Self.error(known) == .xml(.duplicateElement(path: "KeePassFile/Meta/Color")))
        #expect(Self.error(known, options: KDBXOpenOptions.tests(maximumXMLElements: 3))
            == .xml(.elementLimitExceeded(path: "KeePassFile/Meta/Color")))
    }

    @Test("An element after the document element is malformed, a second KeePassFile included (never a second document)")
    func afterDocumentElement() {
        for trailing in ["<x/>", "<KeePassFile/>", Self.minimal] {
            guard case .xml(.malformed) = Self.error(Self.minimal + trailing) else {
                Issue.record("accepted or wrong error after the document: \(trailing.prefix(20))")
                continue
            }
        }
    }

    @Test("Cancellation is asked every 4 096 elements")
    func cancellation() {
        let many = String(repeating: "<x/>", count: 5_000)
        let xml = Self.minimal.replacingOccurrences(of: "<Meta>", with: "<Meta>\(many)")
        #expect(Self.error(xml, options: KDBXOpenOptions.tests(shouldCancel: { true })) == .cancelled)
        #expect(Self.error(Self.minimal, options: KDBXOpenOptions.tests(shouldCancel: { true })) == nil)
    }

    @Test("Malformed documents: typed error, also where Linux XMLParser.parse() reports success (LOT-007)",
          arguments: ["", "   ", "<KeePassFile>", "<KeePassFile><Meta></KeePassFile>", minimal + "<x/>",
                      "<KeePassFile><Meta></Meta><Root><Group><UUID>AAAAAAAAAAAAAAAAAAAAAA==</UUID></Group></Root>",
                      "<KeePassFile a='1' a='2'/>", "<KeePassFile>\u{1}</KeePassFile>", "not xml"])
    func malformed(xml: String) {
        guard case .xml(.malformed) = Self.error(xml) else {
            Issue.record("accepted or wrong error: \(String(describing: Self.error(xml)))")
            return
        }
    }

    /// The minimal document with `bytes` inserted before `</Meta>`, read; and the insertion offset.
    static func insertingBeforeMetaEnd(_ inserted: [UInt8]) -> (error: KDBXError?, offset: Int) {
        var bytes = Array(Self.minimal.utf8)
        let offset = bytes.firstRange(of: Array("</Meta>".utf8))?.lowerBound ?? 0
        bytes.insert(contentsOf: inserted, at: offset)
        let configuration = DatabaseXMLReader.Configuration(stream: nil, options: .tests())
        do {
            _ = try DatabaseXMLReader.read(bytes[...], configuration: configuration)
            return (nil, offset)
        } catch {
            return (error, offset)
        }
    }

    @Test("Bytes that are not UTF-8 are refused before parsing, with their offset (Linux XMLParser crashes on them)",
          arguments: [[0x80], [0xC0, 0xAF], [0xE0, 0x80, 0xAF], [0xED, 0xA0, 0x80], [0xF4, 0x90, 0x80, 0x80], [0xE2, 0x82], [0xFF]])
    func invalidUTF8(sequence: [UInt8]) {
        let result = Self.insertingBeforeMetaEnd(sequence)
        #expect(result.error == .xml(.notUTF8(offset: result.offset)))
    }

    @Test("Well-formed multi-byte UTF-8 passes the check; Linux crash input (a non-UTF-8 element name) is refused")
    func validUTF8() {
        #expect(Self.insertingBeforeMetaEnd(Array("<X>é 日本 🔐</X>".utf8)).error == nil)
        var bytes = Array(Self.minimal.utf8)
        bytes.insert(contentsOf: [0x3C, 0x41, 0xDC, 0x67, 0x2F, 0x3E], at: bytes.firstRange(of: Array("</Meta>".utf8))?.lowerBound ?? 0)
        let configuration = DatabaseXMLReader.Configuration(stream: nil, options: .tests())
        #expect(throws: KDBXError.xml(.notUTF8(offset: 21))) { try DatabaseXMLReader.read(bytes[...], configuration: configuration) }
    }

    @Test("An XML declaration naming another encoding is refused; UTF-8 in any case is accepted")
    func declaredEncoding() {
        #expect(Self.error("<?xml version=\"1.0\" encoding=\"ISO-8859-1\"?>" + Self.minimal) == .xml(.notUTF8(offset: 30)))
        #expect(Self.error("<?xml version='1.0' encoding = 'utf-8' standalone='yes'?>" + Self.minimal) == nil)
        #expect(Self.error("<?xml version=\"1.0\"?>" + Self.minimal) == nil)
    }

    @Test("Schema errors carry the element path")
    func schemaErrors() {
        let zero = Reader.zero
        #expect(Self.error("<Database/>") == .xml(.notKeePassFile("Database")))
        #expect(Self.error("<KeePassFile><Meta/></KeePassFile>") == .xml(.missingElement(path: "KeePassFile/Root")))
        #expect(Self.error("<KeePassFile><Root/></KeePassFile>") == .xml(.missingElement(path: "KeePassFile/Root/Group")))
        #expect(Self.error("<KeePassFile><Root><Group/></Root></KeePassFile>")
            == .xml(.missingElement(path: "KeePassFile/Root/Group/UUID")))
        #expect(Self.error(Reader.document(group: "<UUID>\(zero)</UUID>"))
            == .xml(.duplicateElement(path: "KeePassFile/Root/Group/UUID")))
        #expect(Self.error(Reader.document(root: "<Group><UUID>\(zero)</UUID></Group>"))
            == .xml(.duplicateElement(path: "KeePassFile/Root/Group")))
        #expect(Self.error(Reader.document(group: "<Times/><Times/>")) == .xml(.duplicateElement(path: "KeePassFile/Root/Group/Times")))
        #expect(Self.error(Reader.document(group: "<IconID>-1</IconID>")) == .xml(.invalidValue(path: "KeePassFile/Root/Group/IconID")))
        #expect(Self.error(Reader.document(group: Reader.entry("<Times><CreationTime>soon</CreationTime></Times>")))
            == .xml(.invalidValue(path: "KeePassFile/Root/Group/Entry/Times/CreationTime")))
        #expect(Self.error(Reader.document(group: "<Entry><UUID>AAAA</UUID></Entry>"))
            == .xml(.invalidValue(path: "KeePassFile/Root/Group/Entry/UUID")))
        #expect(Self.error(Reader.document(group: "text")) == .xml(.unexpectedText(path: "KeePassFile/Root/Group")))
        #expect(Self.error(Reader.document(group: Reader.entry("<String><Value>v</Value></String>")))
            == .xml(.missingElement(path: "KeePassFile/Root/Group/Entry/String/Key")))
        #expect(Self.error(Reader.document(group: Reader.entry("<Binary><Key>k</Key><Value>inline</Value></Binary>")))
            == .xml(.invalidValue(path: "KeePassFile/Root/Group/Entry/Binary/Value")))
        #expect(Self.error(Reader.document(meta: "<CustomIcons><Icon><UUID>\(zero)</UUID></Icon></CustomIcons>"))
            == .xml(.missingElement(path: "KeePassFile/Meta/CustomIcons/Icon/Data")))
    }

    /// Markup fragments the byte mutations alone rarely build: instructions, declarations, CDATA, comments, character
    /// references, namespace prefixes, a DTD.
    static let tokens: [[UInt8]] = ["<?pi?>", "<?xml?>", "<?xml version=\"1.0\"?>", "<?a b?>", "<![CDATA[x]]>", "<!-- c -->",
                                    "&#65;", "&#x1F510;", "&#0;", "&amp;", "&x;", "a:", "xmlns:a=\"u\" ", "<a:b/>", "<!DOCTYPE x>",
                                    "<!ENTITY e \"v\">", "]]>", "-->", "<?xml version=\"1.0\">", "\u{0}", "\u{FEFF}", "\"",
                                    "' a='1'",
                                    "&lt;", "&#x;"].map { Array($0.utf8) }

    @Test("Random mutations of a valid document never crash: each one parses or gives a typed error",
          arguments: [10, 11, 12, 13] as [UInt64])
    func mutations(seed: UInt64) throws {
        let masker = try Reader.Masker()
        let secret = try masker.mask("value")
        let declaration = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n"
        let base = Array((declaration + Reader.document(meta: "<Generator a=\"1\">G</Generator><X><![CDATA[c]]></X>", group: Reader.entry(
            "<String><Key>Password</Key><Value Protected=\"True\">\(secret)</Value></String><Times><Expires>True</Expires></Times>"
            + "<!-- note --><Tags>&#65;&amp;</Tags>"))).utf8)
        var generator = SplitMix64(seed: seed)
        for _ in 0..<300 {
            var bytes = base
            for _ in 0...Int(generator.next() % 4) {
                let index = Int(generator.next() % UInt64(bytes.count))
                switch generator.next() % 4 {
                case 0: bytes[index] = UInt8(truncatingIfNeeded: generator.next())
                case 1: bytes.remove(at: index)
                case 2: bytes.insert(Array("<>/=\"&;?!:".utf8)[Int(generator.next() % 10)], at: index)
                default: bytes.insert(contentsOf: Self.tokens[Int(generator.next() % UInt64(Self.tokens.count))], at: index)
                }
            }
            let configuration = DatabaseXMLReader.Configuration(stream: try Reader.stream(), options: .tests())
            _ = try? DatabaseXMLReader.read(bytes[...], configuration: configuration)
        }
    }
}
