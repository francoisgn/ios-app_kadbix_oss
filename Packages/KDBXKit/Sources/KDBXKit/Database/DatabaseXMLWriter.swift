// SPDX-License-Identifier: MPL-2.0
import Foundation

/// Why the model cannot be written as XML. `path` is the element path from the document element, joined with "/", as
/// in `DatabaseXMLError`.
public enum DatabaseXMLWriteError: Error, Equatable, Sendable {
    /// A text or attribute value holds a character XML 1.0 cannot carry, even as a character reference (§2.2 `Char`:
    /// a control character other than tab, LF and CR, U+FFFE, U+FFFF): refused rather than written into a file no
    /// reader opens.
    case invalidCharacter(path: String)
    /// An unknown element or attribute (`UnknownXML`, public and mutable) has a name that is not an XML name.
    case invalidName(path: String)
    /// The namespace declarations a save has to add (KDBX-NOTES G42) pass what a file may hold: too many on one tag
    /// (`XMLPreScan.maximumDeclarations`), or too long in all for unknown content (`maximumUnknownXMLBytes`). Such a file could not
    /// be read back.
    case namespaceLimitExceeded(path: String)
    /// A protected value cannot be masked: the keystream ran out (2^32 ChaCha20 blocks; no real database gets there).
    case protectedValue(path: String, InnerRandomStreamError)
}

/// Streaming writer of the KeePass XML document (https://keepass.info/help/download/KDBX_XML.xsd, "KDBX 4.1 XML
/// Schema"): one pass over the model straight to UTF-8 bytes, no DOM (lesson K1), the inverse of `DatabaseXMLReader`.
///
/// - Children are written in the order of the XSD sequences (`TGroup`, `TEntry`, `TAutoType` are "actually unordered
///   except for" their lists, whose order is kept), as KeePass 2.62 writes them (LOT-011 fixtures, black box).
/// - Unknown content goes back where it was read (KDBX-NOTES G4): each unknown element before the first known child
///   whose index in its container reaches the element's `position` (so at the same index when the writer writes the
///   same known children), past the end last; unknown attributes on the element that carried them. It keeps the namespaces
///   it was read with: a declaration that is not in force here is written again (KDBX-NOTES G42).
/// - Protected values (entry `String/Value` that is `.protected`, a known leaf that kept `Protected="True"`, protected
///   unknown text) are masked with `stream`, a fresh inner stream, in document order (kdbx.html "Inner encryption",
///   KDBX-NOTES G10, lesson K5): the order the reader unmasks them in.
/// - Times are Base64 of the Int64 seconds (KDBX 4, G9); `TBool` is "True"/"False", `TNullableBoolEx` "Null" too.
/// - What is absent stays absent: an optional element is written when the model has it, a text element when it is not
///   empty (the reader reads an empty element as absent), so the 4.1 items appear only when used (G8).
///   `Meta/HeaderHash` is never written: it exists only in KDBX 3.1, and Kadbix writes KDBX 4.x only (a 3.1 vault
///   is upgraded to a 4.x copy, never saved in place: docs/DECISIONS.md `format.kdbx31_save`).
final class DatabaseXMLWriter {
    typealias WriteError = DatabaseXMLWriteError

    /// The unknown elements of one container and how many children have been written there: the writer's cursor for
    /// interleaving them (`UnknownXML`, LOT-013 note).
    struct Children {
        fileprivate let pending: [UnknownXMLElement]
        private var next = 0
        /// Element children written so far in the container, known and unknown.
        fileprivate(set) var count = 0

        init(_ unknown: UnknownXML, container: String) {
            pending = unknown.elements.enumerated()
                .filter { $0.element.container == container }
                .sorted { ($0.element.position, $0.offset) < ($1.element.position, $1.offset) }
                .map(\.element)
        }

        var isEmpty: Bool { pending.isEmpty }

        /// The next unknown element due before the next known child (all of them when `all`).
        fileprivate mutating func due(all: Bool) -> UnknownXMLElement? {
            guard next < pending.count, all || pending[next].position <= count else { return nil }
            next += 1
            count += 1
            return pending[next - 1]
        }
    }

    /// Content of a known leaf.
    enum LeafContent {
        case text(String)
        /// Masked with the stream before it is written.
        case protected([UInt8])
    }

    private static let forbiddenNameBytes = Set("<>&\"'=/?! ".utf8)
    private static let declaration = Array(#"<?xml version="1.0" encoding="utf-8" standalone="yes"?>"#.utf8)

    private let stream: InnerRandomStream
    /// Holds the inner stream key (`after`) and every unprotected text: the final size is not
    /// known, so the storage left at each growth is wiped.
    private var output = SecretBuffer()
    private var depth = 0
    /// The namespace declarations in force among the known elements that are open.
    private var scope = XMLNamespaceScope()
    /// Where the document starts in `output`, and the bytes of the namespace declarations added to it.
    private var start = 0, addedBytes = 0
    private var path: [String] = []

    private init(stream: InnerRandomStream) {
        self.stream = stream
    }

    /// The XML document of `database` (its `meta`, `root`, `deletedObjects` and `unknown`; the pool and the format
    /// version belong to the file around it), protected values masked with `stream` from its current state.
    /// `after`: bytes the output starts with (the inner header), so the document is written into the one buffer the
    /// caller wipes instead of being copied there. On a throw, the partial output is wiped.
    static func write(_ database: Database, stream: InnerRandomStream, after prefix: [UInt8] = []) throws(WriteError) -> [UInt8] {
        let writer = DatabaseXMLWriter(stream: stream)
        writer.output.reserve(adding: prefix.count + 64 * 1_024)
        writer.output.append(contentsOf: prefix)
        writer.start = writer.output.count
        writer.output.append(contentsOf: declaration)
        var top = Children(UnknownXML(), container: "")
        do {
            try writer.document(database, in: &top)
        } catch {
            writer.output.wipe()
            throw error
        }
        writer.output.append(0x0A)
        return writer.output.bytes
    }

    // MARK: - Elements

    /// A modelled element with children: its own unknown attributes (element "") and unknown children (container "").
    func node(
        _ name: String, unknown: UnknownXML, in parent: inout Children,
        body: (inout Children) throws(WriteError) -> Void
    ) throws(WriteError) {
        try container(name, path: "", unknown: unknown, in: &parent, body: body)
    }

    /// An element whose unknown attributes are under `path` and unknown children in container `path` of `unknown`.
    func container(
        _ name: String, path containerPath: String, unknown: UnknownXML, in parent: inout Children,
        body: (inout Children) throws(WriteError) -> Void
    ) throws(WriteError) {
        var children = Children(unknown, container: containerPath)
        let needs = children.isEmpty ? [] : children.pending.flatMap(\.namespaces)
        try open(name, attributes: Self.attributes(unknown, of: containerPath), needs: needs, in: &parent) { () throws(WriteError) in
            try body(&children)
            try flush(&children, all: true)
        }
    }

    /// A list element (`History`, `CustomData`, `CustomIcons`…; the last component of `containerPath`), written when it
    /// has items or unknown content.
    func list<Item>(
        _ items: [Item], container containerPath: String, unknown: UnknownXML, in parent: inout Children,
        write: (Item, inout Children) throws(WriteError) -> Void
    ) throws(WriteError) {
        let name = String(containerPath.split(separator: "/").last ?? "")
        guard !items.isEmpty || !Children(unknown, container: containerPath).isEmpty
            || unknown.attributes.contains(where: { $0.element == containerPath }) else { return }
        try container(name, path: containerPath, unknown: unknown, in: &parent) { (children: inout Children) throws(WriteError) in
            for item in items { try write(item, &children) }
        }
    }

    /// A text leaf. `always`: written even when empty, as KeePass 2.62 writes the strings it always has (Meta
    /// `Generator`, `DatabaseName`, `DatabaseDescription`, `DefaultUserName`, `Color`; group `Name`, `Notes`,
    /// `DefaultAutoTypeSequence`; entry colours, `OverrideURL`, `Tags`), so readers that expect them find them. Otherwise
    /// an empty value is omitted (the reader reads an empty element as absent) unless it carries unknown attributes.
    func text(
        _ name: String, _ value: String, _ unknown: UnknownXML, _ parent: inout Children, always: Bool = false
    ) throws(WriteError) {
        try leaf(name, value.isEmpty && !always ? nil : value, unknown, &parent)
    }

    /// A known leaf with its unknown attributes; masked when one of them is `Protected="True"` (KDBX-NOTES G10: kept so
    /// that the writer masks it again). Absent when `value` is nil and no unknown attribute is kept for it (G4: an
    /// empty element's attributes are written back on an empty element).
    func leaf(_ name: String, _ value: String?, _ unknown: UnknownXML, _ parent: inout Children) throws(WriteError) {
        let attributes = Self.attributes(unknown, of: name)
        guard value != nil || !attributes.isEmpty else { return }
        let value = value ?? ""
        let isProtected = attributes.contains { $0.name == "Protected" && (try? XMLValue.bool($0.value)) == true }
        try element(name, attributes: attributes, content: isProtected ? .protected(Array(value.utf8)) : .text(value), in: &parent)
    }

    func element(
        _ name: String, attributes: [UnknownXMLAttribute], content: LeafContent, in parent: inout Children
    ) throws(WriteError) {
        try open(name, attributes: attributes, in: &parent, inline: true) { () throws(WriteError) in
            switch content {
            case .text(let text): try escape(text, attribute: false)
            case .protected(let plaintext): try mask(plaintext)
            }
        }
    }

    /// Writes the unknown elements due before the next known child of `children` (all that are left when `all`).
    private func flush(_ children: inout Children, all: Bool = false) throws(WriteError) {
        while let element = children.due(all: all) {
            let missing = scope.missing(for: element)
            try charge(missing[...], beside: element.fragment.attributes)
            try fragment(element.fragment, declaring: missing, indented: true)
        }
    }

    /// One element: the unknown elements due first, then the start tag, `body`, the end tag (`<name/>` when `body`
    /// wrote nothing). `inline`: the content is text, written without indentation. `needs`: the namespaces of its unknown children.
    private func open(
        _ name: String, attributes: [UnknownXMLAttribute], needs: [XMLNamespace] = [], in parent: inout Children, inline: Bool = false,
        body: () throws(WriteError) -> Void
    ) throws(WriteError) {
        try flush(&parent)
        newline()
        path.append(name)
        let entered = attributes.isEmpty && needs.isEmpty ? XMLNamespaceScope.Entered() : scope.enter(attributes, needs: needs)
        if entered.added > 0 {
            try charge(entered.attributes.suffix(entered.added), beside: entered.attributes.dropLast(entered.added))
        }
        try startTag(name, attributes: entered.attributes)
        let mark = output.count
        depth += 1
        try body()
        depth -= 1
        if output.count == mark {
            output.removeLast() // ">"
            output.append(contentsOf: [0x2F, 0x3E]) // "/>"
        } else {
            if !inline { newline() }
            endTag(name)
        }
        if !entered.changes.isEmpty { scope.restore(entered.changes) }
        path.removeLast()
        parent.count += 1
    }

    /// A kept unknown element, content as read: text, protected text masked again, child elements inline (no
    /// indentation inside, which would add text the element did not have). `declaring`: the namespace declarations it lacks here.
    private func fragment(_ fragment: XMLFragment, declaring: [XMLAttribute] = [], indented: Bool) throws(WriteError) {
        try checkName(fragment.name)
        if indented { newline() }
        path.append(fragment.name)
        try startTag(fragment.name, attributes: fragment.attributes + declaring)
        if fragment.content.isEmpty {
            output.removeLast()
            output.append(contentsOf: [0x2F, 0x3E])
        } else {
            for piece in fragment.content {
                switch piece {
                case .text(let text): try escape(text, attribute: false)
                case .protectedText(let secret): try mask(secret.bytes)
                case .element(let child): try self.fragment(child, indented: false)
                }
            }
            endTag(fragment.name)
        }
        path.removeLast()
    }

    /// Counts the declarations added to a tag against what the read-back accepts, before they are written: on the tag with those it
    /// has (`own`), and in all as unknown content of a document as long as this one is so far.
    private func charge(_ added: ArraySlice<XMLAttribute>, beside own: some Sequence<XMLAttribute>) throws(WriteError) {
        guard !added.isEmpty else { return }
        addedBytes += added.reduce(0) { $0 + $1.name.utf8.count + $1.value.utf8.count }
        let count = own.reduce(added.count) { $0 + (XMLNamespace.declaredPrefix($1.name) == nil ? 0 : 1) }
        guard count <= XMLPreScan.maximumDeclarations,
              addedBytes <= DatabaseXMLReader.Limits.unknownBytes(xmlLength: output.count - start) else {
            throw .namespaceLimitExceeded(path: currentPath)
        }
    }

    // MARK: - Bytes

    private func newline() {
        output.append(0x0A)
        output.append(contentsOf: repeatElement(0x09, count: depth))
    }

    private func startTag(_ name: String, attributes: [XMLAttribute]) throws(WriteError) {
        output.append(0x3C)
        output.append(contentsOf: name.utf8)
        for attribute in attributes {
            try checkName(attribute.name)
            output.append(0x20)
            output.append(contentsOf: attribute.name.utf8)
            output.append(contentsOf: [0x3D, 0x22]) // ="
            try escape(attribute.value, attribute: true)
            output.append(0x22)
        }
        output.append(0x3E)
    }

    private func endTag(_ name: String) {
        output.append(contentsOf: [0x3C, 0x2F])
        output.append(contentsOf: name.utf8)
        output.append(0x3E)
    }

    private func mask(_ plaintext: [UInt8]) throws(WriteError) {
        do {
            try output.append(contentsOf: stream.protect(plaintext).utf8)
        } catch {
            throw .protectedValue(path: currentPath, error)
        }
    }

    private var currentPath: String { path.joined(separator: "/") }

    /// XML 1.0 §2.4 and §3.3.3: `&`, `<`, `>` always escaped; CR as a character reference, since a parser turns a
    /// literal CR or CRLF into LF (§2.11); in an attribute also `"`, tab and LF, which attribute-value normalisation
    /// would turn into spaces. A character outside §2.2 `Char` cannot be written at all: refused.
    private func escape(_ text: String, attribute: Bool) throws(WriteError) {
        // The hot loop of a save: room for every byte left to write, so that no append below has to move the buffer; an
        // entity, longer than its byte, asks again.
        var remaining = text.utf8.count
        output.reserve(adding: remaining)
        var previous: (UInt8, UInt8) = (0, 0)
        for byte in text.utf8 {
            if let entity = Self.entity(byte, attribute: attribute) {
                output.reserve(adding: entity.count + remaining)
                output.append(contentsOf: entity)
            } else if Self.refuses(byte, after: previous) {
                throw .invalidCharacter(path: currentPath)
            } else {
                output.appendReserved(byte)
            }
            remaining -= 1
            previous = (previous.1, byte)
        }
    }

    /// True when `escape` writes every character of `text` (XML 1.0 §2.2 `Char`): an editor checks text with it
    /// before a save would refuse it (`EntryDraft.validate`, LOT-040).
    static func canWrite(_ text: String) -> Bool {
        var previous: (UInt8, UInt8) = (0, 0)
        for byte in text.utf8 {
            if refuses(byte, after: previous) { return false }
            previous = (previous.1, byte)
        }
        return true
    }

    /// A byte `escape` cannot write, `previous` being the two bytes before it: a control character other than tab,
    /// LF and CR (CR is written as a reference), or the last byte of U+FFFE or U+FFFF (EF BF BE and EF BF BF, RFC
    /// 3629: 0xEF is never a continuation byte).
    private static func refuses(_ byte: UInt8, after previous: (UInt8, UInt8)) -> Bool {
        (byte < 0x20 && byte != 0x09 && byte != 0x0A && byte != 0x0D)
            || ((byte == 0xBE || byte == 0xBF) && previous == (0xEF, 0xBF))
    }

    private static func entity(_ byte: UInt8, attribute: Bool) -> [UInt8]? {
        switch byte {
        case 0x26: Array("&amp;".utf8)
        case 0x3C: Array("&lt;".utf8)
        case 0x3E: Array("&gt;".utf8)
        case 0x0D: Array("&#xD;".utf8)
        case 0x22 where attribute: Array("&quot;".utf8)
        case 0x0A where attribute: Array("&#xA;".utf8)
        case 0x09 where attribute: Array("&#x9;".utf8)
        default: nil
        }
    }

    /// XML 1.0 §2.3 `Name`, checked loosely: not empty, no markup, quote, `=`, `/` or white space byte, and not starting
    /// with a digit, `-` or `.`. Names the parser reported always pass; this catches a model built by hand.
    private func checkName(_ name: String) throws(WriteError) {
        guard let first = name.utf8.first, !(0x30...0x39).contains(first), first != 0x2D, first != 0x2E,
              !name.utf8.contains(where: { $0 < 0x20 || Self.forbiddenNameBytes.contains($0) }) else {
            throw .invalidName(path: currentPath)
        }
    }
}

// MARK: - Values

extension DatabaseXMLWriter {
    static func time(_ time: KDBXTimestamp?) -> String? {
        guard let time else { return nil }
        var seconds = time.secondsSinceYearOne.littleEndian
        return withUnsafeBytes(of: &seconds) { Data($0).base64EncodedString() }
    }

    static func uuid(_ uuid: UUID?) -> String? {
        guard var value = uuid?.uuid else { return nil }
        return withUnsafeBytes(of: &value) { Data($0).base64EncodedString() }
    }

    static func number(_ number: (some FixedWidthInteger)?) -> String? {
        number.map { String($0) }
    }

    static func bool(_ value: Bool?) -> String? { // swiftlint:disable:this discouraged_optional_boolean
        value.map { $0 ? "True" : "False" }
    }

    static func inheritable(_ value: InheritableSetting?) -> String? {
        switch value {
        case nil: nil
        case .inherit: "Null"
        case .enabled: "True"
        case .disabled: "False"
        }
    }

    static func attributes(_ unknown: UnknownXML, of element: String) -> [UnknownXMLAttribute] {
        unknown.attributes.filter { $0.element == element }
    }
}
