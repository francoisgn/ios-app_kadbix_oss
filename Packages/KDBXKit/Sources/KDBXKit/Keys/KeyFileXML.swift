// SPDX-License-Identifier: MPL-2.0
import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// What the XML reader found in a candidate key file (docs/specs/KDBX-NOTES.md G3, layout in
/// docs/specs/derived/KEEFORGE-132966f.md §G3.2: root `KeyFile`, `Meta/Version`, `Key/Data` with a `Hash` attribute).
enum KeyFileXMLScan: Equatable {
    /// Not a KeePass XML key file: not XML, a DTD without a `KeyFile` element, a parse error before the root
    /// element, or a root other than `KeyFile`. Read as an arbitrary file (KDBX-NOTES G3).
    case notKeyFile
    /// The root is `KeyFile`; text of `Meta/Version` and of `Key/Data`, and the `Hash` attribute of `Data`.
    case keyFile(version: String?, data: String?, hash: String?)

    private static let byteOrderMark: [UInt8] = [0xEF, 0xBB, 0xBF]
    private static let doctype = Array("<!DOCTYPE".utf8)
    private static let keyFileTag = Array("<KeyFile".utf8)

    /// Reads `bytes` as a key file document. A document whose root is `KeyFile` must be well-formed and hold each of
    /// `Version` and `Data` at most once, or it is an error, never a fallback to hashing (docs/agents/LESSONS.md K13).
    static func scan(_ bytes: [UInt8]) throws(KeyFileError) -> KeyFileXMLScan {
        // Cheap gate: KeePass writes UTF-8 (optional BOM), so a key file starts with `<` after optional whitespace.
        let body = bytes.starts(with: byteOrderMark) ? bytes.dropFirst(byteOrderMark.count) : bytes[...]
        guard body.first(where: { !XMLText.isWhitespace($0) }) == UInt8(ascii: "<") else { return .notKeyFile }
        // A DTD is never part of a key file and would let entities expand, so it is never parsed: refused when the
        // document has a `KeyFile` element (a key file the user means, K13), otherwise an arbitrary file.
        if body.firstRange(of: doctype) != nil {
            if containsKeyFileTag(body) { throw .dtdNotAllowed }
            return .notKeyFile
        }
        if try !passesPreScan(bytes, body: body) { return .notKeyFile }

        var document = Data(bytes)
        // The document holds the key: wiped once the parser, which shares its buffer, is gone.
        defer { document.resetBytes(in: 0..<document.count) }
        let reader = parse(document)

        guard reader.rootIsKeyFile else { return .notKeyFile }
        if let duplicate = reader.duplicate { throw .duplicateElement(duplicate) }
        guard reader.wellFormed else { throw .malformedXML }
        return .keyFile(version: reader.version, data: reader.data, hash: reader.hashAttribute)
    }

    /// The allowlist the database reader runs too (`XMLPreScan`): what it refuses (bytes that are not UTF-8, NUL
    /// bytes, a malformed or misplaced declaration, processing instructions, other markup) can crash or stall the
    /// Linux `XMLParser`, so it is never parsed (KDBX-NOTES G3). False: an arbitrary
    /// file (no `KeyFile` element), to hash; with a `KeyFile` element, an error.
    private static func passesPreScan(_ bytes: [UInt8], body: ArraySlice<UInt8>) throws(KeyFileError) -> Bool {
        // Never cancelled: a key file is at most `KeyFile.maximumByteCount`.
        guard let problem = bytes.withUnsafeBufferPointer({ XMLPreScan.check($0, shouldCancel: { false }) }) else { return true }
        guard containsKeyFileTag(body) else { return false }
        switch problem {
        case .doctype: throw .dtdNotAllowed
        case .processingInstruction: throw .processingInstructionNotAllowed
        case .notUTF8, .encoding, .declaration, .markup, .tooManyAttributes, .cancelled: throw .malformedXML
        }
    }

    /// Runs the parser in its own scope so that it no longer holds `document` when the caller wipes it.
    private static func parse(_ document: Data) -> Reader {
        let reader = Reader()
        let parser = XMLParser(data: document)
        parser.shouldResolveExternalEntities = false
        parser.delegate = reader
        // `parse()` alone is not enough: swift-corelibs-foundation (Swift 6.2.4, Linux) returns true for a malformed
        // document while reporting the error, so the error callback and `parserError` are checked too.
        reader.wellFormed = parser.parse() && parser.parserError == nil && !reader.errorOccurred
        return reader
    }

    /// `<KeyFile` followed by whitespace, `>` or `/`: the document has a `KeyFile` element.
    private static func containsKeyFileTag(_ body: ArraySlice<UInt8>) -> Bool {
        var rest = body
        while let range = rest.firstRange(of: keyFileTag) {
            let next = range.upperBound < rest.endIndex ? rest[range.upperBound] : nil
            if let next, XMLText.isWhitespace(next) || next == UInt8(ascii: ">") || next == UInt8(ascii: "/") { return true }
            rest = rest[range.upperBound...]
        }
        return false
    }

    /// SAX reader that keeps only the three values of the layout; unknown elements are ignored (later minor versions).
    private final class Reader: NSObject, XMLParserDelegate {
        private static let versionPath = ["KeyFile", "Meta", "Version"]
        private static let dataPath = ["KeyFile", "Key", "Data"]

        var rootIsKeyFile = false
        var version: String?
        var data: String?
        var hashAttribute: String?
        var duplicate: String?
        var errorOccurred = false
        var wellFormed = false
        private var path: [String] = []

        func parser(_ parser: XMLParser, parseErrorOccurred parseError: any Error) {
            errorOccurred = true
        }

        func parser(
            _ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
            qualifiedName: String?, attributes: [String: String] = [:]
        ) {
            if path.isEmpty { rootIsKeyFile = elementName == "KeyFile" }
            path.append(elementName)
            guard rootIsKeyFile else { return parser.abortParsing() }
            if path == Self.versionPath {
                if version != nil { return fail(parser, duplicate: elementName) }
                version = ""
            } else if path == Self.dataPath {
                if data != nil { return fail(parser, duplicate: elementName) }
                data = ""
                hashAttribute = attributes["Hash"]
            }
        }

        func parser(
            _ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?
        ) {
            path.removeLast()
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            append(string)
        }

        func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
            guard let text = String(bytes: CDATABlock, encoding: .utf8) else {
                errorOccurred = true
                return parser.abortParsing()
            }
            append(text)
        }

        private func append(_ text: String) {
            // Text may arrive in several chunks; only the direct text of Version and Data is kept.
            if path == Self.versionPath {
                version?.append(text)
            } else if path == Self.dataPath {
                data?.append(text)
            }
        }

        private func fail(_ parser: XMLParser, duplicate name: String) {
            duplicate = name
            parser.abortParsing()
        }
    }
}
