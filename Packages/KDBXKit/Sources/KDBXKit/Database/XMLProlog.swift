// SPDX-License-Identifier: MPL-2.0

/// The document prolog: what comes before the document element (XML 1.0 §2.8). A document type declaration is refused
/// (`doctypeNotAllowed`) before the parser sees it, so no entity is ever declared, expanded or fetched.
enum XMLProlog {
    static func check(_ bytes: ArraySlice<UInt8>) throws(DatabaseXMLError) {
        var index = bytes.startIndex
        if bytes[index...].starts(with: [0xEF, 0xBB, 0xBF]) { index += 3 }
        while index < bytes.endIndex {
            let rest = bytes[index...]
            if XMLText.isWhitespace(bytes[index]) {
                index += 1
            } else if rest.starts(with: Array("<?".utf8)) {
                index = end(of: "?>", in: rest)
                if rest.starts(with: Array("<?xml".utf8)) {
                    try checkEncoding(bytes[rest.startIndex..<index], origin: bytes.startIndex)
                }
            } else if rest.starts(with: Array("<!--".utf8)) {
                index = end(of: "-->", in: rest)
            } else if rest.starts(with: Array("<!".utf8)) {
                throw .doctypeNotAllowed
            } else {
                return // the document element, or text the parser refuses
            }
        }
    }

    /// The XML declaration's `encoding` (XML 1.0 §4.3.3), when given, must name UTF-8 (case ignored): another one
    /// would make the parser decode the bytes differently (the document is checked as UTF-8 before parsing).
    private static func checkEncoding(_ declaration: ArraySlice<UInt8>, origin: Int) throws(DatabaseXMLError) {
        guard let name = declaration.firstRange(of: Array("encoding".utf8)) else { return }
        var index = name.upperBound
        func skipWhitespace() {
            while index < declaration.endIndex, XMLText.isWhitespace(declaration[index]) { index += 1 }
        }
        skipWhitespace()
        guard index < declaration.endIndex, declaration[index] == UInt8(ascii: "=") else { return }
        index += 1
        skipWhitespace()
        guard index < declaration.endIndex else { return }
        let quote = declaration[index]
        let valueStart = index + 1
        guard let valueEnd = declaration[valueStart...].firstIndex(of: quote) else { return }
        let value = String(bytes: declaration[valueStart..<valueEnd], encoding: .utf8)?.lowercased()
        guard value == "utf-8" || value == "utf8" else { throw .notUTF8(offset: valueStart - origin) }
    }

    private static func end(of terminator: String, in bytes: ArraySlice<UInt8>) -> Int {
        bytes.firstRange(of: Array(terminator.utf8))?.upperBound ?? bytes.endIndex
    }
}
