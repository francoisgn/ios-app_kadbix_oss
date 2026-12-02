// SPDX-License-Identifier: MPL-2.0
import Foundation

/// Byte checks run on an XML document before Foundation's `XMLParser` sees it, shared by the key file reader
/// (`KeyFileXMLScan`) and the database reader (`DatabaseXMLReader`). Each one refuses input that KeePass never writes
/// and that the parser handles badly (KDBX-NOTES G3, G20):
/// - bytes that are not UTF-8: the Linux `XMLParser` (swift-corelibs-foundation, Swift 6.2.4) crashes on an element
///   name that is not UTF-8;
/// - a document type declaration: no entity is ever declared, expanded or fetched (billion laughs, external entities);
/// - any processing instruction other than the leading XML declaration: the Linux `XMLParser` crashes (null pointer in
///   libxml2) on one without data, `<?pi?>`, anywhere in the document;
/// - an XML declaration naming an encoding other than UTF-8.
/// A raw `<` occurs only in markup (XML 1.0 §2.4: it is escaped in text and forbidden in attribute values), so finding
/// each `<` and skipping comments and CDATA sections finds every declaration and instruction.
enum XMLPreScan {
    /// What the scan refuses, with the byte offset from the start of the scanned bytes.
    enum Problem: Equatable {
        case notUTF8(offset: Int)
        case doctype
        case processingInstruction(offset: Int)
        case encoding(offset: Int)
    }

    /// The first problem of the document, or nil.
    static func check(_ bytes: UnsafeBufferPointer<UInt8>) -> Problem? {
        if let offset = XMLText.firstInvalidUTF8(bytes) { return .notUTF8(offset: offset) }
        var scanner = Scanner(bytes: bytes)
        return scanner.markup()
    }

    private struct Scanner {
        let bytes: UnsafeBufferPointer<UInt8>
        var index = 0

        func starts(with prefix: String, at offset: Int) -> Bool {
            let utf8 = Array(prefix.utf8)
            guard offset + utf8.count <= bytes.count else { return false }
            return utf8.indices.allSatisfy { bytes[offset + $0] == utf8[$0] }
        }

        /// The offset just after the next `terminator` from `offset`, or the end.
        func end(of terminator: String, from offset: Int) -> Int {
            var position = offset
            while position < bytes.count {
                if starts(with: terminator, at: position) { return position + terminator.utf8.count }
                position += 1
            }
            return bytes.count
        }

        mutating func markup() -> Problem? {
            let byteOrderMark = starts(with: "\u{FEFF}", at: 0) ? 3 : 0
            var beforeRoot = true
            index = byteOrderMark
            while let open = bytes[index...].firstIndex(of: UInt8(ascii: "<")) {
                let next = open + 1 < bytes.count ? bytes[open + 1] : 0
                if next != UInt8(ascii: "!") && next != UInt8(ascii: "?") {
                    // An element tag, the common case: no string comparison.
                    if next != UInt8(ascii: "/") { beforeRoot = false }
                    index = open + 1
                } else if starts(with: "<!--", at: open) {
                    index = end(of: "-->", from: open + 4)
                } else if starts(with: "<![CDATA[", at: open) {
                    index = end(of: "]]>", from: open + 9)
                } else if starts(with: "<!", at: open) {
                    // Before the document element, `<!` that is not a comment is a document type declaration; after
                    // it, the parser refuses it as malformed.
                    if beforeRoot { return .doctype }
                    index = open + 2
                } else if starts(with: "<?", at: open) {
                    // XML 1.0 §2.8: the declaration comes first, `<?xml` then white space; anything else is an instruction.
                    let isDeclaration = open == byteOrderMark && starts(with: "<?xml", at: open) && open + 5 < bytes.count
                        && XMLText.isWhitespace(bytes[open + 5])
                    guard isDeclaration else { return .processingInstruction(offset: open) }
                    index = end(of: "?>", from: open + 5)
                    if let offset = encodingProblem(from: open + 5, to: index) { return .encoding(offset: offset) }
                } else {
                    index = open + 1
                }
            }
            return nil
        }

        /// The declaration's `encoding` (XML 1.0 §4.3.3), when given, must name UTF-8 (case ignored); its offset if not.
        func encodingProblem(from start: Int, to end: Int) -> Int? {
            var position = start
            while position < end, !starts(with: "encoding", at: position) { position += 1 }
            guard position < end else { return nil }
            position += 8
            while position < end, XMLText.isWhitespace(bytes[position]) || bytes[position] == UInt8(ascii: "=") { position += 1 }
            guard position < end else { return nil }
            let quote = bytes[position]
            let valueStart = position + 1
            var valueEnd = valueStart
            while valueEnd < end, bytes[valueEnd] != quote { valueEnd += 1 }
            let value = String(bytes: UnsafeBufferPointer(rebasing: bytes[valueStart..<valueEnd]), encoding: .utf8)?.lowercased()
            return value == "utf-8" || value == "utf8" ? nil : valueStart
        }
    }
}
