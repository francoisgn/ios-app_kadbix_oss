// SPDX-License-Identifier: MPL-2.0

// LOT-013: the writer interleaves each unknown element by its `position` against the number of children it actually
// writes in that container (known and unknown together), not against the known children alone; an unknown element
// whose position is past the end goes last. Attributes of kept elements come back sorted by name (the parser does not
// report their order), so a kept element is equal in content, not in bytes. Unknown attributes of a 3.1 pool binary
// are kept on `Meta` under "Binaries/Binary#<ID>" (3.1 is never written back as 3.1: K10).
/// What the model does not know about one modelled element, kept so that a writer (LOT-013) can put it back
/// (KDBX-NOTES G4: preserve unknown elements and attributes; AGENTS.md §0: losing them is data loss).
///
/// Representation:
/// - An unknown child element is kept whole as an `XMLFragment` with its `container` and `position`: `container` is ""
///   for a child of the modelled element itself, or the name of the list element it sits in ("History", "CustomData",
///   "CustomIcons", "Binaries", "DeletedObjects", "Root"); `position` is its zero-based index among the element
///   children of that container, known and unknown together, so a writer interleaves it back at the same place.
/// - An unknown attribute is kept with the name of the element that carried it: "" for the modelled element itself,
///   the name of a known child (`Value`, `UUID`, `History`…) otherwise.
///
/// Each piece also carries the namespaces it had from outside itself (KDBX-NOTES G42), so that it keeps them wherever its object
/// goes: another group, another vault, a merge.
///
/// What the SAX parser (Foundation `XMLParser`) does not report cannot be kept: attribute order (the parser gives a
/// dictionary; attributes are kept sorted by name), quoting, the spelling of character references, CDATA boundaries
/// (kept as text), comments and processing instructions. The content is kept, not the bytes (KDBX-NOTES G4).
public struct UnknownXML: Sendable {
    /// Unknown child elements, in document order.
    public var elements: [UnknownXMLElement] = []
    /// Unknown attributes, in document order of their elements.
    public var attributes: [UnknownXMLAttribute] = []

    /// An empty record.
    public init() {}

    /// True when nothing unknown was found.
    public var isEmpty: Bool { elements.isEmpty && attributes.isEmpty }
}

/// An unknown element and where it was.
public struct UnknownXMLElement: Sendable {
    /// "" for a direct child of the modelled element, else the name of the list element that held it.
    public var container: String
    /// Zero-based index among the element children of `container`.
    public var position: Int
    /// The element, its attributes and its content.
    public var fragment: XMLFragment
    /// The declarations outside `fragment` that the names in it use, sorted by prefix. A name without a prefix and without an
    /// entry here is in no namespace.
    public var namespaces: [XMLNamespace] = []
}

/// An unknown attribute of a known element.
public struct UnknownXMLAttribute: Sendable, Equatable {
    /// "" for the modelled element itself, else the name of the known element that carried it.
    public var element: String
    /// The attribute name, as the parser reported it (with its prefix, if any).
    public var name: String
    /// The attribute value, entities resolved.
    public var value: String
    /// What its prefix stands for; nil without a prefix (no namespace: Namespaces in XML 1.0 §6.2), and for a declaration.
    public var namespace: XMLNamespaceName?
}

/// A kept XML element: name, attributes (sorted by name), and content in document order.
public struct XMLFragment: Sendable {
    /// The element name, as the parser reported it.
    public var name: String
    /// The attributes, sorted by name (the parser does not report their order).
    public var attributes: [XMLAttribute]
    /// Text and child elements, in document order.
    public var content: [XMLFragmentContent]
}

/// One attribute of a kept element.
public struct XMLAttribute: Sendable, Equatable {
    /// The name.
    public var name: String
    /// The value.
    public var value: String
}

/// A piece of a kept element's content.
public enum XMLFragmentContent: Sendable {
    /// Character data (entities resolved, CDATA included).
    case text(String)
    /// The text of an element with `Protected="True"`, unmasked with the inner stream in document order (lesson K5):
    /// the plaintext in wipeable storage, for the writer to mask again.
    case protectedText(SecretBytes)
    /// A child element.
    case element(XMLFragment)
}
