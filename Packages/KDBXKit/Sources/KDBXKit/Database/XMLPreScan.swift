// SPDX-License-Identifier: MPL-2.0
import Foundation

/// An allowlist of the XML that KeePass and KeePassXC write, checked on the bytes before Foundation's `XMLParser` sees
/// them, by both XML readers: the key file reader (`KeyFileXMLScan`) and the database reader (`DatabaseXMLReader`)
/// (KDBX-NOTES G3, G20). The Linux `XMLParser` (swift-corelibs-foundation, Swift 6.2.4, libxml2 2.9.14) crashes on
/// several inputs a denylist kept missing (a non-UTF-8 element name, a processing instruction without data, one hidden
/// behind a malformed declaration or in UTF-16) and spends tens of seconds on others (300 000 attributes), so only
/// these constructs pass, in one linear pass without allocation:
/// - UTF-8 (RFC 3629 §4), an optional UTF-8 byte order mark, no NUL byte (never legal in XML 1.0 §2.2; it is how
///   UTF-16 and UCS-4 look, which libxml2 would otherwise detect and decode);
/// - at offset 0 (after the mark) only, an XML declaration `<?xml` + white space + `version`, `encoding` (UTF-8 only)
///   and `standalone` pseudo-attributes (XML 1.0 §2.8, §4.3.3) with no `<` or `>` before its `?>`;
/// - start tags with at most `maximumAttributes` quoted attributes and `maximumDeclarations` namespace declarations,
///   end tags, text, the five predefined entity
///   references and character references (§4.1, §4.6);
/// - comments and CDATA sections, tolerated (KeePass writes neither).
/// Everything else is refused with its offset: any other processing instruction, a document type declaration, any
/// other `<!`, an undeclared entity reference.
enum XMLPreScan {
    /// What the scan refuses, with the byte offset from the start of the scanned bytes.
    enum Problem: Equatable {
        /// Not UTF-8, or a NUL byte (UTF-16 or UCS-4 included).
        case notUTF8(offset: Int)
        /// A document type declaration.
        case doctype
        /// A processing instruction other than the leading XML declaration.
        case processingInstruction(offset: Int)
        /// An XML declaration naming an encoding other than UTF-8 (the offset of the name).
        case encoding(offset: Int)
        /// An XML declaration that is malformed, or anywhere but at the start.
        case declaration(offset: Int)
        /// Markup outside the allowlist, or unterminated.
        case markup(offset: Int)
        /// A start tag with more than `maximumAttributes` attributes, or more than `maximumDeclarations` declarations.
        case tooManyAttributes(offset: Int)
        /// `shouldCancel` returned true.
        case cancelled
    }

    /// Attributes accepted on one start tag. KeePass and KeePassXC write at most three (`ID`, `Compressed`,
    /// `Protected` on a 3.1 pool binary); 64 leaves room for any later version (lesson K9) and keeps libxml2's
    /// per-tag work small (300 000 attributes cost it 49 s before any callback).
    static let maximumAttributes = 64

    /// Namespace declarations accepted on one start tag, beside its attributes: a save can add some to a tag that is already full
    /// (KDBX-NOTES G42). Twice what a tag could hold when they counted as attributes.
    static let maximumDeclarations = 128

    /// The first problem of the document, or nil. `shouldCancel` is asked at every 8 MiB boundary.
    static func check(_ bytes: UnsafeBufferPointer<UInt8>, shouldCancel: @escaping () -> Bool) -> Problem? {
        if let offset = XMLText.firstInvalidUTF8(bytes) { return .notUTF8(offset: offset) }
        var lexer = Lexer(bytes: bytes, shouldCancel: shouldCancel)
        return lexer.run()
    }

    private struct Lexer {
        let bytes: UnsafeBufferPointer<UInt8>
        let shouldCancel: () -> Bool
        var index = 0
        var beforeRoot = true
        /// `shouldCancel` is asked each time the scan passes another 8 MiB.
        static let pollInterval = 1 << 23
        var nextPoll = Self.pollInterval

        var count: Int { bytes.count }

        func byte(_ offset: Int) -> UInt8 { offset < count ? bytes[offset] : 0 }

        /// True when the ASCII `literal` is at `offset`; compares bytes, allocates nothing.
        func at(_ offset: Int, _ literal: StaticString) -> Bool {
            let length = literal.utf8CodeUnitCount
            guard offset + length <= count else { return false }
            let pointer = literal.utf8Start
            for position in 0..<length where bytes[offset + position] != pointer[position] { return false }
            return true
        }

        mutating func cancelled(at offset: Int) -> Bool {
            guard offset >= nextPoll else { return false }
            nextPoll = offset + Self.pollInterval
            return shouldCancel()
        }

        static func isNameByte(_ byte: UInt8) -> Bool {
            switch byte {
            case 0, 0x09, 0x0A, 0x0D, 0x20, UInt8(ascii: "<"), UInt8(ascii: ">"), UInt8(ascii: "/"), UInt8(ascii: "="),
                 UInt8(ascii: "\""), UInt8(ascii: "'"), UInt8(ascii: "&"), UInt8(ascii: "?"), UInt8(ascii: "!"):
                false
            default: true
            }
        }

        mutating func skipWhitespace() {
            while index < count, XMLText.isWhitespace(bytes[index]) { index += 1 }
        }

        /// One or more name bytes; false if none.
        mutating func name() -> Bool {
            let start = index
            while index < count, Self.isNameByte(bytes[index]) { index += 1 }
            return index > start
        }

        mutating func run() -> Problem? {
            if at(0, "\u{FEFF}") { index = 3 }
            if at(index, "<?"), let problem = declaration() { return problem }
            while index < count {
                if cancelled(at: index) { return .cancelled }
                switch bytes[index] {
                case UInt8(ascii: "<"):
                    if let problem = markup() { return problem }
                case UInt8(ascii: "&"):
                    guard reference() else { return .markup(offset: index) }
                default:
                    skipText()
                }
            }
            return nil
        }

        /// Text: a tight loop to the next `<` or `&`.
        mutating func skipText() {
            index += 1
            while index < count, bytes[index] != UInt8(ascii: "<"), bytes[index] != UInt8(ascii: "&") { index += 1 }
        }

        /// The leading declaration: `<?xml`, white space, pseudo-attributes, `?>`; `version` required.
        mutating func declaration() -> Problem? {
            let start = index
            guard at(index, "<?xml"), XMLText.isWhitespace(byte(index + 5)) else {
                return isDeclarationTarget(at: index) ? .declaration(offset: start) : .processingInstruction(offset: start)
            }
            index += 5
            var hasVersion = false
            while true {
                skipWhitespace()
                if at(index, "?>") {
                    index += 2
                    return hasVersion ? nil : .declaration(offset: start)
                }
                let nameStart = index
                guard name() else { return .declaration(offset: start) }
                let isVersion = at(nameStart, "version") && index - nameStart == 7
                let isEncoding = at(nameStart, "encoding") && index - nameStart == 8
                let isStandalone = at(nameStart, "standalone") && index - nameStart == 10
                guard isVersion || isEncoding || isStandalone else { return .declaration(offset: start) }
                guard let value = quotedValue(allowingReferences: false) else { return .declaration(offset: start) }
                hasVersion = hasVersion || isVersion
                if isEncoding, !isUTF8Name(value) { return .encoding(offset: value.lowerBound) }
            }
        }

        /// `<?xml` followed by white space or `?` (any case: names starting with "xml" are reserved, XML 1.0 §2.6).
        func isDeclarationTarget(at offset: Int) -> Bool {
            guard offset + 5 <= count else { return false }
            let target = (2..<5).map { bytes[offset + $0] | 0x20 }
            let next = byte(offset + 5)
            return target == [UInt8(ascii: "x"), UInt8(ascii: "m"), UInt8(ascii: "l")]
                && (XMLText.isWhitespace(next) || next == UInt8(ascii: "?"))
        }

        func isUTF8Name(_ range: Range<Int>) -> Bool {
            let lowered = range.map { bytes[$0] | (bytes[$0] >= 0x41 && bytes[$0] <= 0x5A ? 0x20 : 0) }
            return lowered == Array("utf-8".utf8) || lowered == Array("utf8".utf8)
        }

        /// `= "value"` or `= 'value'` with white space around `=`; the value's range. No `<` in a value (XML 1.0
        /// §3.1); references checked when allowed, refused otherwise (the declaration).
        mutating func quotedValue(allowingReferences: Bool) -> Range<Int>? {
            skipWhitespace()
            guard byte(index) == UInt8(ascii: "=") else { return nil }
            index += 1
            skipWhitespace()
            let quote = byte(index)
            guard quote == UInt8(ascii: "\"") || quote == UInt8(ascii: "'") else { return nil }
            index += 1
            let start = index
            while index < count, bytes[index] != quote {
                switch bytes[index] {
                case UInt8(ascii: "<"): return nil
                case UInt8(ascii: ">") where !allowingReferences: return nil
                case UInt8(ascii: "&"):
                    guard allowingReferences, reference() else { return nil }
                default: index += 1
                }
            }
            guard index < count else { return nil }
            index += 1
            return start..<(index - 1)
        }

        /// At `&`: `&amp;`, `&lt;`, `&gt;`, `&quot;`, `&apos;`, `&#digits;` or `&#xhex;` (XML 1.0 §4.1, §4.6).
        mutating func reference() -> Bool {
            let start = index + 1
            if byte(start) == UInt8(ascii: "#") {
                let hex = byte(start + 1) == UInt8(ascii: "x")
                var end = start + (hex ? 2 : 1)
                let digitsStart = end
                while end < count, Self.isDigit(bytes[end], hex: hex), end - digitsStart < 8 { end += 1 }
                guard end > digitsStart, byte(end) == UInt8(ascii: ";") else { return false }
                index = end + 1
                return true
            }
            for (literal, length) in [("amp;", 4), ("lt;", 3), ("gt;", 3), ("quot;", 5), ("apos;", 5)] as [(StaticString, Int)]
            where at(start, literal) {
                index = start + length
                return true
            }
            return false
        }

        static func isDigit(_ byte: UInt8, hex: Bool) -> Bool {
            switch byte {
            case UInt8(ascii: "0")...UInt8(ascii: "9"): true
            case UInt8(ascii: "a")...UInt8(ascii: "f"), UInt8(ascii: "A")...UInt8(ascii: "F"): hex
            default: false
            }
        }

        /// At `<`: a comment, a CDATA section, an end tag or a start tag; anything else is refused.
        mutating func markup() -> Problem? {
            let start = index
            switch byte(index + 1) {
            case UInt8(ascii: "!"):
                if at(index, "<!--") { return skip(past: "-->", from: index + 4, start: start) }
                if at(index, "<![CDATA["), !beforeRoot { return skip(past: "]]>", from: index + 9, start: start) }
                return beforeRoot && at(index, "<!DOCTYPE") ? .doctype : .markup(offset: start)
            case UInt8(ascii: "?"):
                return isDeclarationTarget(at: index) ? .declaration(offset: start) : .processingInstruction(offset: start)
            case UInt8(ascii: "/"):
                index += 2
                guard name() else { return .markup(offset: start) }
                skipWhitespace()
                guard byte(index) == UInt8(ascii: ">") else { return .markup(offset: start) }
                index += 1
                return nil
            default:
                return startTag()
            }
        }

        mutating func startTag() -> Problem? {
            let start = index
            index += 1
            guard name() else { return .markup(offset: start) }
            var attributes = 0, declarations = 0
            while true {
                skipWhitespace()
                if byte(index) == UInt8(ascii: ">") {
                    index += 1
                    break
                }
                if at(index, "/>") {
                    index += 2
                    break
                }
                let nameStart = index
                guard name() else { return .markup(offset: start) }
                let isDeclaration = at(nameStart, "xmlns") && (index == nameStart + 5 || byte(nameStart + 5) == UInt8(ascii: ":"))
                guard quotedValue(allowingReferences: true) != nil else { return .markup(offset: start) }
                if isDeclaration { declarations += 1 } else { attributes += 1 }
                if attributes > XMLPreScan.maximumAttributes || declarations > XMLPreScan.maximumDeclarations {
                    return .tooManyAttributes(offset: start)
                }
            }
            beforeRoot = false
            return nil
        }

        /// Moves past the next `terminator` (a comment or CDATA end), or refuses the unterminated construct.
        mutating func skip(past terminator: StaticString, from offset: Int, start: Int) -> Problem? {
            let first = terminator.utf8Start.pointee
            var position = offset
            while position < count {
                if cancelled(at: position) { return .cancelled }
                if bytes[position] == first, at(position, terminator) {
                    index = position + terminator.utf8CodeUnitCount
                    return nil
                }
                position += 1
            }
            return .markup(offset: start)
        }
    }
}
