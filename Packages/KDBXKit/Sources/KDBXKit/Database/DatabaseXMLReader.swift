// SPDX-License-Identifier: MPL-2.0
import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// Streaming reader of the KeePass XML document (https://keepass.info/help/download/KDBX_XML.xsd) with Foundation's
/// SAX `XMLParser`: no DOM, one pass, each element built as its end tag arrives (lesson K1). Protected values are
/// unmasked at their end tag, so in document order, with one inner stream (kdbx.html "Inner encryption", KDBX-NOTES
/// G10, lesson K5), whether the element is modelled or kept as unknown content.
///
/// Hostile input: a document type declaration is refused before parsing (no entity is ever declared or expanded);
/// depth, element count and text length are bounded (`KDBXOpenOptions`); every error is typed with its element path.
final class DatabaseXMLReader: NSObject, XMLParserDelegate {
    /// What an open element is.
    private enum LevelKind {
        case node(any XMLNodeBuilder)
        /// A list element; its children go to `owner`, under the container path.
        case list(String, owner: any XMLNodeBuilder)
        /// A leaf so far (text only).
        case leaf([String: String])
        /// Unknown content being kept.
        case unknown(FragmentBuilder)
    }

    /// One open element.
    private struct Level {
        let name: String
        var kind: LevelKind
        /// Position among the element children of the parent (for unknown content, G4).
        let position: Int
        var children = 0
    }

    /// An unknown element being kept.
    private final class FragmentBuilder {
        var fragment: XMLFragment
        let attributes: [String: String]

        init(name: String, attributes: [String: String]) {
            self.attributes = attributes
            fragment = XMLFragment(
                name: name, attributes: attributes.sorted { $0.key < $1.key }.map { XMLAttribute(name: $0.key, value: $0.value) },
                content: [])
        }
    }

    /// Elements between two `shouldCancel` calls.
    private static let cancelInterval = 4_096

    let configuration: Configuration
    private var levels: [Level] = []
    private var text = ""
    private var elementCount = 0
    /// The limits in force for this document (`KDBXOpenOptions`, nil ones derived from its length).
    let limits: Limits
    /// Unknown items and bytes kept so far (`charge(items:bytes:)`).
    var unknownItems = 0, unknownBytes = 0
    /// The namespaces of the unknown content (KDBX-NOTES G42).
    var namespaces = XMLNamespaceTracker()
    /// Whether an open element declares a namespace: false throughout nearly every file, and asked at each end tag.
    private var hasDeclarations = false
    private var failure: KDBXError?
    private var document: Document?
    /// KDBX 3.1 pool binaries by `ID` (`addPoolBinary`).
    var pool: [Int: InnerBinary] = [:]

    private init(configuration: Configuration, xmlLength: Int) {
        self.configuration = configuration
        limits = Limits(configuration.options, xmlLength: xmlLength)
    }

    /// Reads a whole document: byte checks (`XMLPreScan`), then one SAX pass.
    ///
    /// The parser reads the bytes through an `InputStream`, so libxml2 holds only one chunk at a time: with
    /// `XMLParser(data:)` libxml2 copies the whole document and the parse peaked at 3.6× the XML, against 2.6× here
    /// (docs/PERFORMANCE.md, LOT-010). Foundation's `InputStream(data:)` still copies the bytes once on Linux
    /// (measured), and neither that copy nor libxml2's buffers can be wiped: the plaintext outside `SecretBytes` is
    /// best effort, as everywhere Foundation holds it (AGENTS.md §3.8).
    static func read(_ xml: ArraySlice<UInt8>, configuration: Configuration) throws(KDBXError) -> Document {
        let reader = DatabaseXMLReader(configuration: configuration, xmlLength: xml.count)
        let parsedCleanly = xml.withUnsafeBufferPointer { buffer -> Result<Void, KDBXError> in
            if let problem = XMLPreScan.check(buffer, shouldCancel: configuration.options.shouldCancel) {
                return .failure(Self.error(problem))
            }
            let data = buffer.baseAddress.map {
                Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: $0), count: buffer.count, deallocator: .none)
            } ?? Data()
            let parser = XMLParser(stream: InputStream(data: data))
            parser.shouldResolveExternalEntities = false
            parser.shouldProcessNamespaces = false
            parser.delegate = reader
            // swift-corelibs-foundation returns true from `parse()` for some malformed documents (LOT-007): the error
            // callback and `parserError` are checked too.
            let parsed = parser.parse() && (parser.parserError.map(XMLNamespaceTracker.isNamespaceError) ?? true)
            return parsed ? .success(()) : .failure(.xml(.malformed(line: parser.lineNumber, column: parser.columnNumber)))
        }
        if reader.failure == nil, case .failure(let error) = parsedCleanly { throw error }
        if let failure = reader.failure { throw failure }
        guard var document = reader.document else { throw .xml(.malformed(line: 1, column: 1)) }
        document.binaryPool = try reader.binaryPool()
        return document
    }

    // MARK: - Paths and errors

    /// The path of the open elements, then `child` (a name or a container path).
    func path(_ child: String? = nil) -> String {
        (levels.map(\.name) + (child.map { [$0] } ?? [])).joined(separator: "/")
    }

    private func fail(_ parser: XMLParser, _ error: KDBXError) {
        if failure == nil { failure = error }
        parser.abortParsing()
    }

    private func checkPrefixes(_ parser: XMLParser) {
        guard namespaces.hasUndeclaredPrefix else { return }
        fail(parser, .xml(.malformed(line: parser.lineNumber, column: parser.columnNumber)))
    }

    func parser(_ parser: XMLParser, parseErrorOccurred parseError: any Error) {
        if failure == nil, !XMLNamespaceTracker.isNamespaceError(parseError) {
            failure = .xml(.malformed(line: parser.lineNumber, column: parser.columnNumber))
        }
    }

    // MARK: - SAX callbacks

    func parser(
        _ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
        qualifiedName: String?, attributes: [String: String] = [:]
    ) {
        guard failure == nil else { return parser.abortParsing() }
        // An element after the document element: libxml2 reports the extra content only later.
        guard document == nil else { return fail(parser, .xml(.malformed(line: parser.lineNumber, column: parser.columnNumber))) }
        do {
            try start(elementName, attributes: attributes)
            if configuration.refusesUndeclaredPrefixes { checkPrefixes(parser) }
        } catch {
            fail(parser, error)
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) {
        guard failure == nil else { return parser.abortParsing() }
        do {
            try end()
            if configuration.refusesUndeclaredPrefixes { checkPrefixes(parser) }
        } catch {
            fail(parser, error)
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard failure == nil else { return parser.abortParsing() }
        do {
            try append(string)
        } catch {
            fail(parser, error)
        }
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        guard failure == nil else { return parser.abortParsing() }
        guard let string = String(bytes: CDATABlock, encoding: .utf8) else {
            return fail(parser, .xml(.invalidValue(path: path())))
        }
        do {
            try append(string)
        } catch {
            fail(parser, error)
        }
    }

    // A document type declaration is refused before parsing (`XMLPreScan`); these are a second line of defence.
    func parser(_ parser: XMLParser, foundElementDeclarationWithName elementName: String, model: String) {
        fail(parser, .xml(.doctypeNotAllowed))
    }

    func parser(_ parser: XMLParser, foundInternalEntityDeclarationWithName name: String, value: String?) {
        fail(parser, .xml(.doctypeNotAllowed))
    }

    func parser(_ parser: XMLParser, foundExternalEntityDeclarationWithName name: String, publicID: String?, systemID: String?) {
        fail(parser, .xml(.doctypeNotAllowed))
    }

    /// Called on Linux for an entity reference the document does not declare: not well-formed (XML 1.0 §4.1, WFC
    /// "Entity Declared"); never resolved.
    func parser(_ parser: XMLParser, resolveExternalEntityName name: String, systemID: String?) -> Data? {
        fail(parser, .xml(.malformed(line: parser.lineNumber, column: parser.columnNumber)))
        return nil
    }

    // MARK: - Elements

    private func start(_ name: String, attributes: [String: String]) throws(KDBXError) {
        elementCount += 1
        guard elementCount <= limits.elements else {
            throw .xml(.elementLimitExceeded(path: path(name)))
        }
        if elementCount.isMultiple(of: Self.cancelInterval), configuration.options.shouldCancel() { throw .cancelled }
        guard levels.count < configuration.options.maximumXMLDepth else { throw .xml(.depthLimitExceeded(path: path(name))) }
        try chargeAttributes(attributes, of: name)
        guard let parentIndex = levels.indices.last else {
            guard name == "KeePassFile" else { throw .xml(.notKeePassFile(name)) }
            let builder = DocumentBuilder()
            declare(attributes)
            builder.keep(attributes: attributes, of: "", known: [], reader: self)
            levels.append(Level(name: name, kind: .node(builder), position: 0))
            return
        }
        let position = levels[parentIndex].children
        levels[parentIndex].children += 1
        let kind: LevelKind
        switch levels[parentIndex].kind {
        case .node(let builder):
            declare(attributes)
            kind = try childKind(name, attributes: attributes, owner: builder, container: "")
        case .list(let container, let owner):
            declare(attributes)
            kind = try childKind(name, attributes: attributes, owner: owner, container: container)
        case .leaf(let leafAttributes):
            // A child element: the "leaf" is unknown content after all; its text so far is kept in order.
            let fragment = FragmentBuilder(name: levels[parentIndex].name, attributes: leafAttributes)
            try charge(items: 1, bytes: levels[parentIndex].name.utf8.count, at: name)
            try flushText(into: fragment)
            // Before the child's declarations, which are not in force in its parent.
            namespaces.startUnknown(levels[parentIndex].name, attributes: leafAttributes, depth: parentIndex)
            levels[parentIndex].kind = .unknown(fragment)
            try charge(items: 1, bytes: name.utf8.count, at: name)
            declare(attributes)
            kind = unknown(name, attributes: attributes)
        case .unknown(let fragment):
            try flushText(into: fragment)
            try charge(items: 1, bytes: name.utf8.count, at: name)
            declare(attributes)
            kind = unknown(name, attributes: attributes)
        }
        levels.append(Level(name: name, kind: kind, position: position))
    }

    /// Puts the namespace declarations of a start tag in force. Most tags have no attribute: nothing is touched then.
    private func declare(_ attributes: [String: String]) {
        if !attributes.isEmpty, namespaces.declare(attributes, depth: levels.count) { hasDeclarations = true }
    }

    /// An element inside unknown content.
    private func unknown(_ name: String, attributes: [String: String]) -> LevelKind {
        namespaces.use(name, attributes: attributes)
        return .unknown(FragmentBuilder(name: name, attributes: attributes))
    }

    private func childKind(
        _ name: String, attributes: [String: String], owner: any XMLNodeBuilder, container: String
    ) throws(KDBXError) -> LevelKind {
        switch try owner.child(name, in: container, reader: self) {
        case .node(let builder):
            builder.keep(attributes: attributes, of: "", known: [], reader: self)
            return .node(builder)
        case .list(let list):
            owner.keep(attributes: attributes, of: list, known: [], reader: self)
            return .list(list, owner: owner)
        case .leaf:
            return .leaf(attributes)
        }
    }

    private func end() throws(KDBXError) {
        guard let level = levels.popLast() else { return }
        defer { if hasDeclarations { hasDeclarations = namespaces.leave(depth: levels.count) } }
        let parent = levels.last
        switch level.kind {
        case .node(let builder):
            // Checked with the element still open, so that a missing child's path names it.
            levels.append(level)
            try builder.finish(reader: self)
            levels.removeLast()
            switch parent?.kind {
            case .node(let owner): try owner.attach(builder, in: "", reader: self)
            case .list(let container, let owner): try owner.attach(builder, in: container, reader: self)
            case nil: document = (builder as? DocumentBuilder)?.model
            case .leaf, .unknown: break // a modelled node never opens under a leaf or unknown content
            }
        case .list:
            break
        case .leaf(let attributes):
            let leaf = XMLLeaf(name: level.name, text: text, attributes: attributes)
            text = ""
            try endLeaf(leaf, position: level.position, parent: parent)
        case .unknown(let fragment):
            let isProtected = XMLLeaf(name: level.name, text: "", attributes: fragment.attributes).isProtected
            try finishFragment(fragment, protected: isProtected, path: path(level.name))
            keep(fragment.fragment, position: level.position, parent: parent)
        }
    }

    /// A leaf at its end: the parent takes it, or it is kept as unknown content (its protected text unmasked first).
    private func endLeaf(_ leaf: XMLLeaf, position: Int, parent: Level?) throws(KDBXError) {
        switch parent?.kind {
        case .node(let owner): if try owner.take(leaf, in: "", reader: self) { return }
        case .list(let container, let owner): if try owner.take(leaf, in: container, reader: self) { return }
        case .leaf, .unknown, nil: break
        }
        try charge(items: 1, bytes: leaf.name.utf8.count + leaf.text.utf8.count, at: leaf.name)
        namespaces.startUnknown(leaf.name, attributes: leaf.attributes, depth: levels.count)
        let fragment = FragmentBuilder(name: leaf.name, attributes: leaf.attributes)
        if !leaf.text.isEmpty { fragment.fragment.content.append(.text(leaf.text)) }
        try finishFragment(fragment, protected: leaf.isProtected, path: path(leaf.name))
        keep(fragment.fragment, position: position, parent: parent)
    }

    /// Unknown protected content: its text is unmasked as one value (KDBX-NOTES G10); with child elements it is refused.
    private func finishFragment(_ fragment: FragmentBuilder, protected: Bool, path: String) throws(KDBXError) {
        try flushText(into: fragment)
        guard protected else { return }
        var masked = ""
        for piece in fragment.fragment.content {
            guard case .text(let value) = piece else { throw .xml(.invalidValue(path: path)) }
            masked += value
        }
        fragment.fragment.content = [.protectedText(try unprotect(masked, path: path))]
    }
}

// MARK: - Unknown elements and text

extension DatabaseXMLReader {
    /// Keeps an unknown element in its parent: inside unknown content, or beside the nearest modelled element.
    private func keep(_ fragment: XMLFragment, position: Int, parent: Level?) {
        switch parent?.kind {
        case .node(let owner): keep(fragment, position: position, container: "", owner: owner)
        case .list(let container, let owner): keep(fragment, position: position, container: container, owner: owner)
        case .unknown(let owner): owner.fragment.content.append(.element(fragment))
        case .leaf, nil: break // a leaf with a child became unknown content; the document element is modelled
        }
    }

    private func keep(_ fragment: XMLFragment, position: Int, container: String, owner: any XMLNodeBuilder) {
        owner.keep(UnknownXMLElement(
            container: container, position: position, fragment: fragment, namespaces: namespaces.endUnknown()))
    }

    // MARK: - Text

    private func append(_ string: String) throws(KDBXError) {
        switch levels.last?.kind {
        case .leaf, .unknown:
            text += string
            guard text.utf8.count <= limits.textBytes else {
                throw .xml(.textLimitExceeded(path: path()))
            }
        case .node, .list, nil:
            // Formatting between elements; anything else has no place in the schema.
            guard XMLText.isBlank(string) else { throw .xml(.unexpectedText(path: path())) }
        }
    }

    private func flushText(into fragment: FragmentBuilder) throws(KDBXError) {
        guard !text.isEmpty else { return }
        try charge(items: 0, bytes: text.utf8.count, at: nil)
        fragment.fragment.content.append(.text(text))
        text = ""
    }
}
