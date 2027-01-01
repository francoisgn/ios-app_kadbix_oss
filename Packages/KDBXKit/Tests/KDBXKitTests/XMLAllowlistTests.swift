// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import KDBXKit

/// `XMLPreScan` as an allowlist (review round 2 of PR #72): every input below crashed or stalled the Linux
/// `XMLParser` before; each now gets a typed refusal in process, for the database reader and the key file reader. The
/// refusals are proven by their error and offset, which only the pre-scan gives, never by the time they took (#157). The
/// suite's time limit is only there to name a test that hangs.
@Suite("XML pre-scan: allowlist", .timeLimit(.minutes(10)))
struct XMLAllowlistTests {
    static let minimal = DatabaseXMLReaderTests.document()

    static func error(_ bytes: [UInt8], options: KDBXOpenOptions = .tests()) -> KDBXError? {
        do {
            _ = try DatabaseXMLReader.read(bytes[...], configuration: .init(stream: nil, options: options))
            return nil
        } catch {
            return error
        }
    }

    static func error(_ text: String, options: KDBXOpenOptions = .tests()) -> KDBXError? {
        error(Array(text.utf8), options: options)
    }

    static func keyFile(_ text: String) -> [UInt8] {
        let document = String(bytes: KeyFileTests.xmlV2(), encoding: .utf8) ?? ""
        return Array(document.replacingOccurrences(of: "<?xml version=\"1.0\" encoding=\"UTF-8\"?>", with: text).utf8)
    }

    // MARK: - The declaration (finding 1)

    @Test("A malformed declaration that libxml2 would end at `>` hides no instruction: refused at offset 0",
          arguments: ["<?xml version=\"1.0\"><?pi?>", "<?xml x><?pi?>", "<?xml version=\"1.0\" <?pi?>?>", "<?xml?>",
                      "<?xml encoding=\"UTF-8\"?>", "<?XML version=\"1.0\"?>", "<?xml version=\"1.0\" foo=\"1\"?>",
                      "<?xml version=\"1.0\"", "<?xml version=1.0?>"])
    func malformedDeclaration(declaration: String) {
        #expect(Self.error(declaration + Self.minimal) == .xml(.malformedDeclaration(offset: 0)))
    }

    @Test("The same declarations in a key file: malformed, never parsed")
    func keyFileMalformedDeclaration() {
        for declaration in ["<?xml version=\"1.0\"><?pi?>", "<?xml x><?pi?>"] {
            #expect(throws: KeyFileError.malformedXML, "\(declaration)") { try KeyFile(bytes: Self.keyFile(declaration)) }
        }
    }

    @Test("White space before the declaration: the declaration is not at the start, a typed error (XML 1.0 §2.8)")
    func leadingWhitespace() {
        #expect(Self.error("  <?xml version=\"1.0\"?>" + Self.minimal) == .xml(.malformedDeclaration(offset: 2)))
        #expect(throws: KeyFileError.malformedXML) { try KeyFile(bytes: Self.keyFile("\n<?xml version=\"1.0\"?>")) }
        // Without a declaration, leading white space is fine.
        #expect(Self.error("\n  " + Self.minimal) == nil)
    }

    @Test("Declarations KeePass and KeePassXC write pass: version, encoding UTF-8 any case, standalone, a BOM")
    func validDeclarations() {
        for declaration in ["<?xml version=\"1.0\" encoding=\"utf-8\" standalone=\"yes\"?>\n", "<?xml version='1.0'?>",
                            "\u{FEFF}<?xml version=\"1.0\" encoding=\"UTF-8\"?>", "<?xml version = \"1.0\"  ?>"] {
            #expect(Self.error(declaration + Self.minimal) == nil, "\(declaration)")
        }
    }

    // MARK: - UTF-16 and UCS-4 (finding 2)

    static func encoded(_ text: String, _ encoding: String) -> [UInt8] {
        let units = Array(text.utf8) // ASCII documents: one code unit per byte
        switch encoding {
        case "UTF-16LE": return units.flatMap { [$0, 0] }
        case "UTF-16BE": return units.flatMap { [0, $0] }
        case "UCS-4LE": return units.flatMap { [$0, 0, 0, 0] }
        default: return units.flatMap { [0, 0, 0, $0] }
        }
    }

    static let laughs = "<!DOCTYPE KeePassFile [<!ENTITY a \"aaaaaaaaaa\"><!ENTITY b \"&a;&a;&a;&a;&a;&a;&a;&a;\">]>"
        + minimal.replacingOccurrences(of: "<Meta>", with: "<Meta><Generator>&b;</Generator><?pi?>")

    @Test("UTF-16 and UCS-4 without a BOM (NUL bytes) are refused before libxml2 can detect them: no PI, no DOCTYPE",
          arguments: ["UTF-16LE", "UTF-16BE", "UCS-4LE", "UCS-4BE"])
    func wideEncodings(encoding: String) {
        for document in [Self.minimal, "<?pi?>" + Self.minimal, Self.laughs] {
            let bytes = Self.encoded(document, encoding)
            let firstNUL = bytes.firstIndex(of: 0) ?? -1
            #expect(Self.error(bytes) == .xml(.notUTF8(offset: firstNUL)), "\(encoding)")
        }
        // A key file in that encoding has no ASCII `<KeyFile`: an arbitrary file, hashed, never parsed.
        let keyFile = Self.encoded("<?xml version=\"1.0\"?><!DOCTYPE KeyFile [<!ENTITY a \"x\">]><KeyFile><?pi?></KeyFile>", encoding)
        #expect((try? KeyFile(bytes: keyFile))?.format == .hashed)
    }

    @Test("UTF-16 and UTF-32 byte order marks are refused (not UTF-8)")
    func wideByteOrderMarks() {
        for mark: [UInt8] in [[0xFF, 0xFE], [0xFE, 0xFF], [0x00, 0x00, 0xFE, 0xFF], [0xFF, 0xFE, 0x00, 0x00]] {
            #expect(Self.error(mark + Self.encoded(Self.minimal, "UTF-16LE")) == .xml(.notUTF8(offset: 0)))
        }
    }

    // MARK: - Cost (findings 3 and 4)

    /// libxml2 itself refuses a comment or CDATA section above 10 MB (XML_MAX_TEXT_LENGTH, #70): typed, after a scan
    /// that stays linear. That the scan is linear has no proof here but the suite's time limit; its speed is measured by
    /// the opt-in benchmark `preScan` (docs/PERFORMANCE.md).
    @Test("Long comment, CDATA section or unterminated declaration: typed outcome")
    func longConstructs() {
        let filler = String(repeating: "x", count: 8 << 20)
        #expect(Self.error("<!--" + filler + "-->" + Self.minimal) == nil)
        let cdata = Self.minimal.replacingOccurrences(of: "<Meta>", with: "<Meta><DatabaseName><![CDATA[" + filler + "]]></DatabaseName>")
        #expect(Self.error(cdata) == nil)
        let huge = String(repeating: "x", count: 16 << 20)
        guard case .xml(.malformed) = Self.error("<!--" + huge + "-->" + Self.minimal) else {
            Issue.record("a 16 MiB comment: not the typed libxml2 refusal")
            return
        }
        #expect(Self.error("<?xml version=\"" + huge) == .xml(.malformedDeclaration(offset: 0)))
        #expect(Self.error("<!--" + huge) == .xml(.markupNotAllowed(offset: 0)))
    }

    @Test("The pre-scan asks shouldCancel at every 8 MiB boundary")
    func cancellation() {
        let long = "<!--" + String(repeating: "x", count: 20 << 20) + "-->" + Self.minimal
        #expect(Self.error(long, options: KDBXOpenOptions.tests(shouldCancel: { true })) == .cancelled)
    }

    @Test("More than 64 attributes on one start tag are refused before libxml2 (300 000 cost it 49 s); 64 pass")
    func attributes() {
        func tag(_ count: Int) -> String {
            Self.minimal.replacingOccurrences(of: "<Meta>", with: "<Meta><X" + (0..<count).map { " a\($0)=\"1\"" }.joined() + "/>")
        }
        let offset = Array(tag(65).utf8).firstRange(of: Array("<X ".utf8))?.lowerBound ?? -1
        #expect(Self.error(tag(64)) == nil)
        #expect(Self.error(tag(65)) == .xml(.tooManyAttributes(offset: offset)))
        #expect(Self.error(tag(300_000)) == .xml(.tooManyAttributes(offset: offset)))
        // The scan stops at the 65th: broken markup after it is never reached.
        let broken = tag(65).replacingOccurrences(of: " a64=\"1\"/>", with: " a64=\"1\" a65=1/>")
        #expect(Self.error(broken) == .xml(.tooManyAttributes(offset: offset)))
    }

    @Test("Namespace declarations count apart from the attributes: 128 beside 64 pass, one more is refused")
    func declarations() {
        func error(_ attributes: Int, _ declarations: Int) -> KDBXError? {
            let names = (0..<attributes).map { " xmlnsa\($0)=\"1\"" } + (0..<declarations).map { " xmlns:a\($0)=\"urn:1\"" }
            return Self.error(Self.minimal.replacingOccurrences(of: "<Meta>", with: "<Meta><X" + names.joined() + "/>"))
        }
        #expect(error(64, 128) == nil)
        for (attributes, declarations) in [(64, 129), (65, 0)] {
            if case .xml(.tooManyAttributes) = error(attributes, declarations) { continue }
            Issue.record("\(attributes) attributes, \(declarations) declarations")
        }
    }

    // MARK: - The rest of the allowlist

    @Test("Outside the allowlist: undeclared entity, `<!` after the root, CDATA before the root, broken tags",
          arguments: ["&nbsp;", "&#;", "&#x;", "&amp", "<!ELEMENT a ANY>", "<X a=1/>", "<X a=\"<\"/>", "< X/>", "</>", "<X/ >"])
    func refused(fragment: String) {
        let document = Self.minimal.replacingOccurrences(of: "<Meta>", with: "<Meta>" + fragment)
        let offset = Array(document.utf8).firstRange(of: Array(fragment.utf8))?.lowerBound ?? -1
        #expect(Self.error(document) == .xml(.markupNotAllowed(offset: offset)), "\(fragment)")
        #expect(Self.error("<![CDATA[x]]>" + Self.minimal) == .xml(.markupNotAllowed(offset: 0)))
    }

    @Test("Inside the allowlist: predefined and character references, comments, CDATA, `>` in text and values")
    func accepted() throws {
        let content = "<Generator a=\"x &gt; y &#233;\">&lt;&amp;&quot;&apos;&gt;&#65;&#x1F510; > <!-- c --><![CDATA[<&>]]></Generator>"
        let document = try DatabaseXMLReaderTests.read(Self.minimal.replacingOccurrences(of: "<Meta>", with: "<Meta>" + content))
        #expect(document.meta.generator == "<&\"'>A🔐 > <&>")
    }

    // MARK: - Unknown budget (finding 5)

    @Test("50 000 small entries with one unknown plugin element each fit the default unknown budget (K9)")
    func manySmallEntriesWithUnknown() throws {
        let entry = "<Entry><UUID>AQIDBAUGBwgJCgsMDQ4PEA==</UUID><P/></Entry>"
        let group = String(repeating: entry, count: 50_000)
        let document = try DatabaseXMLReaderTests.read(DatabaseXMLReaderTests.document(group: group))
        #expect(document.root.entries.count == 50_000)
        #expect(document.root.entries.allSatisfy { $0.unknown.elements.count == 1 })
    }

    // MARK: - Fuzz of key files (finding 7)

    static let keyFileTokens: [[UInt8]] = ["<?pi?>", "<?xml?>", "<?xml version=\"1.0\">", "<![CDATA[x]]>", "<!-- c -->",
                                           "<!DOCTYPE x>", "&#65;", "&x;", "\u{0}", "\u{FEFF}", "<KeyFile>", "</Data>",
                                           " Hash=\"00\"", "?>", "]]>"].map { Array($0.utf8) }

    @Test("Random mutations of a key file with markup tokens never crash: a key, or a typed error",
          arguments: [20, 21, 22, 23] as [UInt64])
    func keyFileMutations(seed: UInt64) {
        let base = KeyFileTests.xmlV2()
        var generator = SplitMix64(seed: seed)
        for _ in 0..<300 {
            var bytes = base
            for _ in 0...Int(generator.next() % 3) {
                let index = Int(generator.next() % UInt64(bytes.count))
                switch generator.next() % 3 {
                case 0: bytes[index] = UInt8(truncatingIfNeeded: generator.next())
                case 1: bytes.remove(at: index)
                default: bytes.insert(contentsOf: Self.keyFileTokens[Int(generator.next() % UInt64(Self.keyFileTokens.count))], at: index)
                }
            }
            _ = try? KeyFile(bytes: bytes)
        }
    }
}
