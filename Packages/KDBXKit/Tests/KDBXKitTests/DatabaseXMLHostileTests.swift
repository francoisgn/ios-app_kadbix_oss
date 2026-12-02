// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import KDBXKit

/// Hostile and malformed XML documents: typed errors with the element path, never a hang or a crash (AGENTS.md §3.6,
/// lesson K1). Each test is bounded in time.
@Suite("Database XML reader: hostile input")
struct DatabaseXMLHostileTests {
    typealias Reader = DatabaseXMLReaderTests

    /// The error of reading `xml`, and a check that it took less than `seconds`.
    static func error(_ xml: String, options: KDBXOpenOptions = .init(), seconds: Int = 5) -> KDBXError? {
        let started = ContinuousClock.now
        defer { #expect(ContinuousClock.now - started < .seconds(seconds), "no hang") }
        return Reader.error(xml, options: options)
    }

    static let minimal = Reader.document()

    @Test("A document type declaration is refused before parsing: plain, after a comment and a PI, with a BOM")
    func doctype() {
        let body = Self.minimal
        for prolog in ["<!DOCTYPE KeePassFile>", "<?xml version=\"1.0\"?>\n<!-- c --><?pi x?>\n<!DOCTYPE KeePassFile []>",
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
        let external = "<!DOCTYPE KeePassFile [<!ENTITY x SYSTEM \"file:///etc/passwd\">]>"
            + Self.minimal.replacingOccurrences(of: "<Meta>", with: "<Meta><Generator>&x;</Generator>")
        #expect(Self.error(external) == .xml(.doctypeNotAllowed))
        // Without a DTD, an entity reference is undefined: not well-formed.
        guard case .xml(.malformed) = Self.error(Self.minimal.replacingOccurrences(of: "<Meta>", with: "<Meta><Generator>&x;</Generator>"))
        else { Issue.record("undefined entity accepted"); return }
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
        guard case .xml(.depthLimitExceeded(let custom)) = Self.error(xml, options: KDBXOpenOptions(maximumXMLDepth: 10)) else {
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
        #expect(Self.error(Self.withName(length: 2_000), options: KDBXOpenOptions(maximumXMLTextBytes: 1_024))
            == .xml(.textLimitExceeded(path: "KeePassFile/Meta/DatabaseName")))
    }

    /// libxml2 refuses a text node above XML_MAX_TEXT_LENGTH (10 000 000 bytes) unless the caller sets XML_PARSE_HUGE,
    /// which Foundation's `XMLParser` does not offer (seen on Linux, swift-corelibs-foundation with libxml2 2.9.14):
    /// a typed error, never a hang. KDBX-NOTES G4 records the limit; #70 tracks a way around it.
    @Test("Huge text: 9.5 MB parses; above libxml2's 10 MB text limit, a typed error and no hang")
    func hugeText() throws {
        let started = ContinuousClock.now
        #expect(try Reader.read(Self.withName(length: 9_500_000)).meta.databaseName.utf8.count == 9_500_000)
        switch Self.error(Self.withName(length: 16 << 20), seconds: 20) {
        case nil: break // a platform libxml2 without the limit
        case .xml(.malformed): break
        case let other: Issue.record("unexpected \(String(describing: other))")
        }
        #expect(ContinuousClock.now - started < .seconds(30))
    }

    @Test("More elements than the limit: typed error")
    func elementLimit() {
        let many = String(repeating: "<x/>", count: 100)
        let xml = Self.minimal.replacingOccurrences(of: "<Meta>", with: "<Meta>\(many)")
        #expect(Self.error(xml, options: KDBXOpenOptions(maximumXMLElements: 50))
            == .xml(.elementLimitExceeded(path: "KeePassFile/Meta/x")))
    }

    @Test("Cancellation is asked every 4 096 elements")
    func cancellation() {
        let many = String(repeating: "<x/>", count: 5_000)
        let xml = Self.minimal.replacingOccurrences(of: "<Meta>", with: "<Meta>\(many)")
        #expect(Self.error(xml, options: KDBXOpenOptions(shouldCancel: { true })) == .cancelled)
        #expect(Self.error(Self.minimal, options: KDBXOpenOptions(shouldCancel: { true })) == nil)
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
        let configuration = DatabaseXMLReader.Configuration(stream: nil, options: .init())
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
        let configuration = DatabaseXMLReader.Configuration(stream: nil, options: .init())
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

    @Test("Random mutations of a valid document never crash: each one parses or gives a typed error")
    func mutations() throws {
        let masker = try Reader.Masker()
        let secret = try masker.mask("value")
        let base = Array(Reader.document(group: Reader.entry(
            "<String><Key>Password</Key><Value Protected=\"True\">\(secret)</Value></String><Times><Expires>True</Expires></Times>")).utf8)
        var generator = SplitMix64(seed: 10)
        for _ in 0..<500 {
            var bytes = base
            for _ in 0...Int(generator.next() % 4) {
                let index = Int(generator.next() % UInt64(bytes.count))
                switch generator.next() % 3 {
                case 0: bytes[index] = UInt8(truncatingIfNeeded: generator.next())
                case 1: bytes.remove(at: index)
                default: bytes.insert(Array("<>/=\"&;".utf8)[Int(generator.next() % 7)], at: index)
                }
            }
            let configuration = DatabaseXMLReader.Configuration(stream: try Reader.stream(), options: .init())
            _ = try? DatabaseXMLReader.read(bytes[...], configuration: configuration)
        }
    }
}
