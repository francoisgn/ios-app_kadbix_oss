// SPDX-License-Identifier: MPL-2.0
import Foundation

/// Why the XML document of a database is refused. `path` is the element path from the document element, joined with
/// "/" (for example "KeePassFile/Root/Group/Entry/Times/CreationTime").
public enum DatabaseXMLError: Error, Equatable, Sendable {
    /// Not well-formed XML (Foundation `XMLParser` error), at a 1-based line and column; also an empty document, and, in the
    /// read-back of a save only, a prefix that nothing declares (KDBX-NOTES G42).
    case malformed(line: Int, column: Int)
    /// The document is not UTF-8 (kdbx.html: strings are UTF-8): a byte sequence that is not well-formed UTF-8 or
    /// a NUL byte (UTF-16, UCS-4) at `offset`, or an XML declaration naming another encoding (its offset). Checked
    /// before parsing: Foundation's `XMLParser` on Linux (swift-corelibs-foundation, Swift 6.2.4) crashes on an element
    /// name that is not UTF-8.
    case notUTF8(offset: Int)
    /// A processing instruction other than the leading XML declaration, at `offset`: KeePass writes none, and the Linux
    /// `XMLParser` crashes on one without data (`<?pi?>`); refused before parsing (KDBX-NOTES G20).
    case processingInstructionNotAllowed(offset: Int)
    /// The XML declaration at `offset` is malformed (a `<` or `>` before its `?>`, an unknown pseudo-attribute, no
    /// `version`) or not at the start of the document (white space before it included): refused before parsing,
    /// since libxml2 and the pre-scan would not agree on where it ends (KDBX-NOTES G20).
    case malformedDeclaration(offset: Int)
    /// Markup outside what KeePass writes (`XMLPreScan` allowlist) at `offset`: a `<!` other than a comment or a CDATA
    /// section, an entity reference other than the five predefined ones, a malformed or unterminated tag, comment or
    /// CDATA section.
    case markupNotAllowed(offset: Int)
    /// A start tag at `offset` has more than 64 attributes (`XMLPreScan.maximumAttributes`), or more than 128
    /// namespace declarations (`maximumDeclarations`).
    case tooManyAttributes(offset: Int)
    /// The document has a document type declaration: refused before parsing, so that no entity is ever declared or
    /// expanded (billion laughs, external entities). KeePass writes none.
    case doctypeNotAllowed
    /// The document element is not `KeePassFile` (its name).
    case notKeePassFile(String)
    /// A required element is absent (XSD: `Root`, `Root/Group`, `UUID` of a group, an entry, an icon or a deleted
    /// object, `Data` of an icon, `Key` of a string, a binary or a custom data item, `Value/@Ref` of a binary).
    case missingElement(path: String)
    /// A modelled element that occurs at most once occurs again: which one to keep would be a guess (G15 rule).
    case duplicateElement(path: String)
    /// A modelled element's text or attribute is not a value of its schema type.
    case invalidValue(path: String)
    /// Text other than white space between the child elements of a modelled element.
    case unexpectedText(path: String)
    /// Nesting deeper than `KDBXOpenOptions.maximumXMLDepth`.
    case depthLimitExceeded(path: String)
    /// More elements than `KDBXOpenOptions.maximumXMLElements`.
    case elementLimitExceeded(path: String)
    /// More unknown content (elements outside the model, attributes it does not read, their text) than
    /// `KDBXOpenOptions.maximumUnknownXMLItems` or `maximumUnknownXMLBytes` (lesson K1).
    case unknownContentLimitExceeded(path: String)
    /// An element's text is longer than `KDBXOpenOptions.maximumXMLTextBytes`.
    case textLimitExceeded(path: String)
    /// A `Protected="True"` value cannot be unmasked (not Base64, or the keystream ran out).
    case protectedValue(path: String, InnerRandomStreamError)
    /// A `Protected="True"` value in a document read without an inner stream (plain XML).
    case protectedValueWithoutStream(path: String)
    /// A KDBX 3.1 `Meta/Binaries/Binary` with `Compressed="True"` does not decompress.
    case attachment(path: String, GZipError)
}

/// Opening a KDBX file to its database model (docs/specs/README.md §1.2, §1.4, §1.8).
public enum KDBXDatabase {
    /// Verifies, decrypts and parses a KDBX 4.x or 3.1 file: `KDBXFile.decryptPayload`, then `Database(payload:)`.
    public static func open(_ data: Data, key: CompositeKey, options: KDBXOpenOptions) throws(KDBXError) -> Database {
        let payload = try KDBXFile.decryptPayload(from: data, key: key, options: options)
        return try Database(payload: payload, options: options)
    }
}

extension Database {
    /// Parses a decrypted payload. KDBX 4: the inner header gives the inner stream and the binary pool, the XML follows
    /// it. KDBX 3.1: the outer header gives the inner stream (fields 10, 8), the pool is `Meta/Binaries`, and
    /// `Meta/HeaderHash`, when present, must equal the SHA-256 of the outer header (lesson K8; absent: accepted,
    /// KDBX-NOTES G1).
    public init(payload: DecryptedPayload, options: KDBXOpenOptions) throws(KDBXError) {
        try self.init(payload: payload, options: options, refusesUndeclaredPrefixes: false)
    }

    /// `refusesUndeclaredPrefixes`: see `DatabaseXMLReader.Configuration`.
    init(payload: DecryptedPayload, options: KDBXOpenOptions, refusesUndeclaredPrefixes: Bool) throws(KDBXError) {
        let bytes = payload.bytes
        if payload.header.version.major >= 4 {
            let innerHeader: InnerHeader
            do {
                innerHeader = try payload.innerHeader()
            } catch {
                throw .innerHeader(error)
            }
            let stream = try Self.stream { () throws(InnerRandomStreamError) in try innerHeader.makeInnerRandomStream() }
            let document = try DatabaseXMLReader.read(
                bytes[innerHeader.xmlOffset...],
                configuration: .init(stream: stream, refusesUndeclaredPrefixes: refusesUndeclaredPrefixes, options: options))
            self.init(formatVersion: payload.header.version, document: document, binaries: innerHeader.binaries)
            saveSettings = KDBXSaveSettings(header: payload.header, innerHeader: innerHeader)
        } else {
            let stream = try Self.stream { () throws(InnerRandomStreamError) in try payload.makeLegacyInnerRandomStream() }
            let configuration = DatabaseXMLReader.Configuration(
                stream: stream, expectedHeaderHash: payload.headerHash, readsBinaryPool: true,
                refusesUndeclaredPrefixes: refusesUndeclaredPrefixes, options: options)
            let document = try DatabaseXMLReader.read(bytes[...], configuration: configuration)
            self.init(formatVersion: payload.header.version, document: document, binaries: document.binaryPool)
            saveSettings = KDBXSaveSettings(header: payload.header, innerHeader: nil)
        }
    }

    init(formatVersion: FormatVersion, document: DatabaseXMLReader.Document, binaries: [InnerBinary]) {
        self.init(
            formatVersion: formatVersion, meta: document.meta, root: document.root, deletedObjects: document.deletedObjects,
            binaries: binaries, unknown: document.unknown, saveSettings: nil)
    }

    private static func stream(
        _ make: () throws(InnerRandomStreamError) -> InnerRandomStream?
    ) throws(KDBXError) -> InnerRandomStream? {
        do {
            return try make()
        } catch {
            throw .innerStream(error)
        }
    }
}
