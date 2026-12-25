// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import KDBXKit

/// The byte checks both XML readers run before Foundation's `XMLParser` (`XMLPreScan`): processing instructions crash
/// the Linux parser (null pointer in libxml2 on `<?pi?>`), so they are refused before it runs, in a database document
/// (KDBX-NOTES G20) and in a key file (G3). A crash here kills the whole test process: that is the red these tests saw.
@Suite("XML pre-scan: processing instructions and encodings")
struct XMLPreScanTests {
    static let minimal = DatabaseXMLReaderTests.document()

    /// A document with `instruction` at a marked place, and the instruction's offset.
    struct Case: Sendable, CustomTestStringConvertible {
        let document: String
        let marker: String
        var testDescription: String { document.prefix(60) + "…" }

        var offset: Int {
            let utf8 = document.utf8
            return utf8.firstRange(of: marker.utf8).map { utf8.distance(from: utf8.startIndex, to: $0.lowerBound) } ?? -1
        }
    }

    static let cases: [Case] = [
        Case(document: "<?pi?>" + minimal, marker: "<?pi?>"),
        Case(document: minimal.replacingOccurrences(of: "<Meta>", with: "<Meta><?pi?>"), marker: "<?pi?>"),
        Case(document: minimal + "<?pi?>", marker: "<?pi?>"),
        Case(document: "<?xml version=\"1.0\"?>" + minimal.replacingOccurrences(of: "</Meta>", with: "<?xml?></Meta>"), marker: "<?xml?>"),
        Case(document: "<?xml version=\"1.0\"?><?xml-stylesheet type=\"text/xsl\" href=\"a.xsl\"?>" + minimal, marker: "<?xml-stylesheet"),
        Case(document: "<?xml?>" + minimal, marker: "<?xml?>"),
        Case(document: "<!-- c --><?pi data?>" + minimal, marker: "<?pi"),
        Case(document: "\u{FEFF}<?pi?>" + minimal, marker: "<?pi?>")
    ]

    @Test("A processing instruction anywhere is refused before parsing, with its offset (no crash)", arguments: cases)
    func databaseInstruction(testCase: Case) {
        // `<?xml` with no white space after it is a declaration in the wrong form, not an instruction.
        let expected: DatabaseXMLError = testCase.marker == "<?xml?>"
            ? .malformedDeclaration(offset: testCase.offset) : .processingInstructionNotAllowed(offset: testCase.offset)
        #expect(DatabaseXMLReaderTests.error(testCase.document) == .xml(expected))
    }

    @Test("The leading XML declaration is not an instruction; `<?` inside a comment or CDATA is text")
    func allowed() {
        #expect(DatabaseXMLReaderTests.error("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n" + Self.minimal) == nil)
        #expect(DatabaseXMLReaderTests.error("<!-- <?pi?> -->" + Self.minimal) == nil)
        let cdata = Self.minimal.replacingOccurrences(of: "<Meta>", with: "<Meta><Generator><![CDATA[<?pi?> <!x]]></Generator>")
        #expect((try? DatabaseXMLReaderTests.read(cdata))?.meta.generator == "<?pi?> <!x")
    }

    @Test("Through the public entry point: a valid KDBX 4 file whose XML has `<?pi?>` is refused, typed")
    func endToEnd() throws {
        let key = DatabaseXMLReaderTests.streamKey
        let xml = Array(("<?pi?>" + Self.minimal).utf8)
        let data = try KDBXFileTests.rebuilt(plaintext: GZip.compress(DatabaseParseBenchmark.innerHeader(key: key) + xml))
        #expect(throws: KDBXError.xml(.processingInstructionNotAllowed(offset: 0))) {
            try KDBXDatabase.open(data, key: KDBXFileTests.argon2dAES.key(), options: .tests())
        }
    }

    // MARK: - Key files (KDBX-NOTES G3)

    static func keyFile(inserting text: String, after anchor: String) -> [UInt8] {
        let document = String(bytes: KeyFileTests.xmlV2(), encoding: .utf8) ?? ""
        return Array(document.replacingOccurrences(of: anchor, with: anchor + text).utf8)
    }

    @Test("A key file with a processing instruction is refused, never parsed: after the declaration, inside, after")
    func keyFileInstruction() {
        for (text, anchor) in [("<?pi?>", "?>"), ("<?pi?>", "<Meta>"), ("<?xml-stylesheet href=\"a\"?>", "?>")] {
            #expect(throws: KeyFileError.processingInstructionNotAllowed, "\(text) after \(anchor)") {
                try KeyFile(bytes: Self.keyFile(inserting: text, after: anchor))
            }
        }
    }

    @Test("A key file with a declaration anywhere but at the start is malformed, never parsed")
    func keyFileLateDeclaration() {
        #expect(throws: KeyFileError.malformedXML) { try KeyFile(bytes: Self.keyFile(inserting: "<?xml?>", after: "</KeyFile>")) }
    }

    @Test("A key file that is not UTF-8 is malformed (never parsed); without a KeyFile element it is hashed")
    func keyFileNotUTF8() throws {
        // The element name that crashes the Linux parser: `<A` 0xDC `g/>`.
        var bytes = Self.keyFile(inserting: "<AZg/>", after: "<Meta>")
        let marker = try #require(bytes.firstRange(of: Array("<AZg".utf8)))
        bytes[marker.lowerBound + 2] = 0xDC
        #expect(throws: KeyFileError.malformedXML) { try KeyFile(bytes: bytes) }
        let other = Array("<Notes><?pi?></Notes>".utf8)
        #expect(try KeyFile(bytes: other).format == .hashed)
    }
}
