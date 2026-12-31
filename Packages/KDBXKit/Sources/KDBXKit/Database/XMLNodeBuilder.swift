// SPDX-License-Identifier: MPL-2.0
import Foundation

/// A model value that keeps what the reader does not know (KDBX-NOTES G4).
protocol KeepsUnknownXML {
    var unknown: UnknownXML { get set }
}

extension Meta: KeepsUnknownXML {}
extension MemoryProtection: KeepsUnknownXML {}
extension CustomIcon: KeepsUnknownXML {}
extension CustomDataItem: KeepsUnknownXML {}
extension Times: KeepsUnknownXML {}
extension Group: KeepsUnknownXML {}
extension Entry: KeepsUnknownXML {}
extension EntryField: KeepsUnknownXML {}
extension EntryBinary: KeepsUnknownXML {}
extension AutoType: KeepsUnknownXML {}
extension AutoTypeAssociation: KeepsUnknownXML {}
extension DeletedObject: KeepsUnknownXML {}

/// What a child element of a modelled element is.
enum XMLChildKind {
    /// A modelled element with children of its own.
    case node(any XMLNodeBuilder)
    /// A list element (`History`, `CustomData`…) whose children belong to the same builder, under this container path.
    case list(String)
    /// Anything else: read as a leaf (text only); the builder takes it at its end or it is kept as unknown.
    case leaf
}

/// A leaf element at its end: its text (entities resolved) and its attributes.
struct XMLLeaf {
    let name: String
    let text: String
    let attributes: [String: String]

    /// `Protected="True"` (XSD `GProtectedData`, `TBool`): the text is masked by the inner stream.
    var isProtected: Bool {
        attributes["Protected"].map { (try? XMLValue.bool($0)) == true } ?? false
    }
}

/// Builds one modelled element from its children, as the SAX reader meets them (`DatabaseXMLReader`).
protocol XMLNodeBuilder: AnyObject {
    /// What the child `name` of this element (`container` "") or of one of its lists is.
    func child(_ name: String, in container: String, reader: DatabaseXMLReader) throws(KDBXError) -> XMLChildKind
    /// Takes a leaf child, unmasking it first when it is protected; false when the leaf is not modelled here (the reader
    /// keeps it as unknown and unmasks it then). A builder that returns false must not have consumed the inner stream.
    func take(_ leaf: XMLLeaf, in container: String, reader: DatabaseXMLReader) throws(KDBXError) -> Bool
    /// Takes a finished child node.
    func attach(_ child: any XMLNodeBuilder, in container: String, reader: DatabaseXMLReader) throws(KDBXError)
    /// Checks what is required once the element ends.
    func finish(reader: DatabaseXMLReader) throws(KDBXError)
    /// Keeps an unknown child element.
    func keep(_ element: UnknownXMLElement)
    /// Keeps the unknown attributes of this element ("") or of a known child (its name).
    func keep(attributes: [String: String], of element: String, known: Set<String>, reader: DatabaseXMLReader)
}

/// How a leaf sets a field of `Model` from its text.
struct LeafSetter<Model>: Sendable {
    let set: @Sendable (inout Model, String) throws(XMLValue.Invalid) -> Void

    static func text(_ path: WritableKeyPath<Model, String> & Sendable) -> Self {
        Self { model, text in model[keyPath: path] = text }
    }

    static func optionalText(_ path: WritableKeyPath<Model, String?> & Sendable) -> Self {
        Self { model, text in model[keyPath: path] = text }
    }

    static func bool(_ path: WritableKeyPath<Model, Bool?> & Sendable) -> Self { // swiftlint:disable:this discouraged_optional_boolean
        Self { model, text throws(XMLValue.Invalid) in model[keyPath: path] = try XMLValue.bool(text) }
    }

    static func inheritable(_ path: WritableKeyPath<Model, InheritableSetting?> & Sendable) -> Self {
        Self { model, text throws(XMLValue.Invalid) in model[keyPath: path] = try XMLValue.inheritable(text) }
    }

    static func timestamp(_ path: WritableKeyPath<Model, KDBXTimestamp?> & Sendable) -> Self {
        Self { model, text throws(XMLValue.Invalid) in model[keyPath: path] = try XMLValue.timestamp(text) }
    }

    static func uuid(_ path: WritableKeyPath<Model, UUID?> & Sendable) -> Self {
        Self { model, text throws(XMLValue.Invalid) in model[keyPath: path] = try XMLValue.uuid(text) }
    }

    /// A required UUID (`Group`, `Entry`, `Icon`, `DeletedObject`): empty is invalid.
    static func requiredUUID(_ path: WritableKeyPath<Model, UUID> & Sendable) -> Self {
        Self { model, text throws(XMLValue.Invalid) in
            guard let uuid = try XMLValue.uuid(text) else { throw XMLValue.Invalid() }
            model[keyPath: path] = uuid
        }
    }

    static func bytes(_ path: WritableKeyPath<Model, [UInt8]> & Sendable) -> Self {
        Self { model, text throws(XMLValue.Invalid) in model[keyPath: path] = try XMLValue.base64(text) ?? [] }
    }

    static func optionalBytes(_ path: WritableKeyPath<Model, [UInt8]?> & Sendable) -> Self {
        Self { model, text throws(XMLValue.Invalid) in model[keyPath: path] = try XMLValue.base64(text) }
    }

    static func integer<T: FixedWidthInteger & Sendable>(
        _ path: WritableKeyPath<Model, T?> & Sendable, minimum: T = .min
    ) -> Self {
        Self { model, text throws(XMLValue.Invalid) in model[keyPath: path] = try XMLValue.integer(text, minimum: minimum) }
    }
}

/// A builder for a model value with a table of leaf setters; subclasses add their nodes and lists.
class ModelBuilder<Model: KeepsUnknownXML>: XMLNodeBuilder {
    var model: Model
    /// Leaf and list names already met: a second one is a duplicate.
    private(set) var seen: [String] = []
    private let leaves: [String: LeafSetter<Model>]
    private let required: [String]

    init(_ model: Model, leaves: [String: LeafSetter<Model>], required: [String] = []) {
        self.model = model
        self.leaves = leaves
        self.required = required
    }

    /// Marks `name` (a child name or a container path) as met; a second time is `duplicateElement` at `element` (the
    /// child name under the open element) or `name`.
    func markSeen(_ name: String, reader: DatabaseXMLReader, at element: String? = nil) throws(KDBXError) {
        guard !seen.contains(name) else { throw .xml(.duplicateElement(path: reader.path(element ?? name))) }
        seen.append(name)
    }

    func child(_ name: String, in container: String, reader: DatabaseXMLReader) throws(KDBXError) -> XMLChildKind {
        .leaf
    }

    func take(_ leaf: XMLLeaf, in container: String, reader: DatabaseXMLReader) throws(KDBXError) -> Bool {
        guard container.isEmpty, let setter = leaves[leaf.name] else { return false }
        try markSeen(leaf.name, reader: reader)
        var text = leaf.text
        if leaf.isProtected {
            // A scalar the schema does not protect (`Group/Notes Protected="True"`): unmasked here, at its end tag, in
            // document order (K5); the plaintext lands in the field's own type (not `SecretBytes`) and the `Protected`
            // attribute is kept below, so the writer masks it again (KDBX-NOTES G10).
            let secret = try reader.unprotect(leaf.text, path: reader.path(leaf.name))
            guard let plaintext = String(bytes: secret.bytes, encoding: .utf8) else {
                throw .xml(.invalidValue(path: reader.path(leaf.name)))
            }
            text = plaintext
        }
        do {
            try setter.set(&model, text)
        } catch {
            throw .xml(.invalidValue(path: reader.path(leaf.name)))
        }
        keep(attributes: leaf.attributes, of: leaf.name, known: [], reader: reader)
        return true
    }

    func attach(_ child: any XMLNodeBuilder, in container: String, reader: DatabaseXMLReader) throws(KDBXError) {}

    func finish(reader: DatabaseXMLReader) throws(KDBXError) {
        if let missing = required.first(where: { !seen.contains($0) }) {
            throw .xml(.missingElement(path: reader.path(missing)))
        }
    }

    func keep(_ element: UnknownXMLElement) {
        model.unknown.elements.append(element)
    }

    func keep(attributes: [String: String], of element: String, known: Set<String>, reader: DatabaseXMLReader) {
        for (name, value) in attributes.sorted(by: { $0.key < $1.key }) where !known.contains(name) {
            model.unknown.attributes.append(UnknownXMLAttribute(
                element: element, name: name, value: value, namespace: reader.namespaces.address(ofAttribute: name)))
        }
    }
}
