// SPDX-License-Identifier: MPL-2.0
import Foundation

// Namespaces in XML 1.0 (https://www.w3.org/TR/xml-names/) for unknown content only (KDBX-NOTES G42): a prefix means the address
// that the nearest enclosing declaration gives it, so unknown content that moves away from that declaration would change its
// meaning, or lose it (§5 "Prefix Declared"). The reader records what each piece took from outside itself; the writer declares it
// again where it is no longer in force. The names of the KeePass schema are matched as written, whatever their namespace.

/// A namespace declaration: what `prefix` stands for.
public struct XMLNamespace: Sendable {
    /// The prefix; "" for the default namespace, which applies to element names without a prefix.
    public var prefix: String
    /// The namespace name; "" (default namespace only): no namespace.
    public var name: XMLNamespaceName

    /// The prefix an attribute with this name declares: "" for `xmlns`, `p` for `xmlns:p`, nil for any other attribute (§3).
    static func declaredPrefix(_ attribute: String) -> String? {
        let name = attribute.utf8
        // The first byte settles it for nearly all of them.
        guard name.first == UInt8(ascii: "x"), name.starts(with: "xmlns".utf8) else { return nil }
        if name.count == 5 { return "" }
        let rest = name.dropFirst(5)
        return rest.first == UInt8(ascii: ":") ? String(rest.dropFirst()) : nil
    }

    /// `name` cut at its first colon (§4); "" as the prefix when it has none.
    static func split(_ name: String) -> (prefix: String, local: String) {
        guard let colon = name.utf8.firstIndex(of: UInt8(ascii: ":")) else { return ("", name) }
        // One byte past the colon, not one `Character`: U+200C and U+200D may start a name (XML 1.0 §2.3) and join the colon there.
        return (String(name[..<colon]), String(name[name.utf8.index(after: colon)...]))
    }

    /// `xml` needs no declaration, and `xmlns` cannot have one (§3).
    static func isReserved(_ prefix: String) -> Bool { prefix == "xml" || prefix == "xmlns" }

    /// The address given to a prefix that a file uses and nothing declares (KDBX-NOTES G42): not a namespace of anyone, the same on
    /// every device, one for each prefix. A UUID made for this (RFC 9562), the prefix as the fragment (RFC 8141 §2.3.3).
    static func placeholder(for prefix: String) -> String {
        "urn:uuid:8b0f2c1e-6d0a-4c39-9a57-3f1f6e2d7b94#"
            + (prefix.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed) ?? "")
    }
}

/// A namespace name, a URI (§2.1), compared byte for byte (§2.3) through a fingerprint made once, where the declaration is read:
/// all that uses the declaration shares it.
public struct XMLNamespaceName: Sendable, Hashable {
    /// The URI as written.
    public let address: String
    /// Its SHA-256.
    let fingerprint: [UInt8]

    init(_ address: String) {
        self.address = address
        fingerprint = PlatformCrypto.sha256(Array(address.utf8))
    }

    /// No namespace (§6.2).
    static let none = Self("")

    var isEmpty: Bool { address.isEmpty }

    /// Whether the two URIs have the same bytes.
    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.fingerprint == rhs.fingerprint }

    /// Hashes what `==` compares.
    public func hash(into hasher: inout Hasher) { hasher.combine(fingerprint) }
}

/// Text compared by its bytes, as XML does: `String` takes two spellings that Unicode calls equivalent as the same.
struct ExactText: Hashable {
    let text: String

    init(_ text: String) { self.text = text }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.text.utf8.elementsEqual(rhs.text.utf8) }

    func hash(into hasher: inout Hasher) {
        for byte in text.utf8 { hasher.combine(byte) }
    }
}

/// The declarations in force at one place of a document. One table, changed on the way in and put back on the way out: a copy for
/// each element would cost the declarations of the file times its elements.
struct XMLNamespaceScope {
    struct Binding {
        let name: XMLNamespaceName
        /// The depth of the element that declares it.
        let depth: Int
    }

    /// What a declaration replaced.
    struct Change {
        fileprivate let prefix: ExactText
        fileprivate let previous: Binding?
    }

    private var bindings: [ExactText: Binding] = [:]

    var isEmpty: Bool { bindings.isEmpty }

    subscript(prefix: String) -> Binding? { bindings.isEmpty ? nil : bindings[ExactText(prefix)] }

    /// Whether `namespace` is in force; no namespace is what a name without a prefix has when nothing is declared (§6.2).
    func holds(_ namespace: XMLNamespace) -> Bool {
        guard let binding = self[namespace.prefix] else { return namespace.prefix.isEmpty && namespace.name.isEmpty }
        return binding.name == namespace.name
    }

    mutating func declare(_ namespace: XMLNamespace, depth: Int = 0) -> Change {
        let prefix = ExactText(namespace.prefix)
        return Change(prefix: prefix, previous: bindings.updateValue(Binding(name: namespace.name, depth: depth), forKey: prefix))
    }

    mutating func restore(_ changes: [Change]) {
        for change in changes.reversed() { bindings[change.prefix] = change.previous }
    }
}

// MARK: Writing

extension XMLNamespaceScope {
    /// The start tag of a known element.
    struct Entered {
        var attributes: [XMLAttribute] = []
        /// How many of them, the last ones, are declarations that the element did not have.
        var added = 0
        var changes: [Change] = []
    }

    /// Enters a known element: its attributes as they must be written so that each keeps its namespace, with the declarations that
    /// they and its unknown children (`needs`) lack here. `restore(changes)` leaves it.
    mutating func enter(
        _ attributes: [UnknownXMLAttribute], needs: [XMLNamespace]
    ) -> Entered {
        var written = attributes.map { XMLAttribute(name: $0.name, value: $0.value) }
        guard !needs.isEmpty || attributes.contains(where: { $0.namespace != nil || XMLNamespace.declaredPrefix($0.name) != nil })
        else { return Entered(attributes: written) }
        var changes: [Change] = []
        /// Prefixes whose meaning is settled on this tag: declared by it, or used by one of its attributes as they are outside.
        var settled = Set<ExactText>()
        var declared = 0
        for attribute in attributes {
            guard let prefix = XMLNamespace.declaredPrefix(attribute.name) else { continue }
            settled.insert(ExactText(prefix))
            declared += 1
            changes.append(declare(XMLNamespace(prefix: prefix, name: XMLNamespaceName(attribute.value))))
        }
        func add(_ namespace: XMLNamespace) {
            settled.insert(ExactText(namespace.prefix))
            declared += 1
            changes.append(declare(namespace))
            written.append(XMLAttribute(name: "xmlns:" + namespace.prefix, value: namespace.name.address))
        }
        // No attribute takes the name of another of this tag, as it was or as it has become.
        var names = Set(attributes.map { ExactText($0.name) })
        // The last number given to each prefix: a merge can put many attributes on one tag.
        var numbers: [ExactText: Int] = [:]
        for (index, attribute) in attributes.enumerated() {
            guard let name = attribute.namespace else { continue }
            let (prefix, local) = XMLNamespace.split(attribute.name)
            var namespace = XMLNamespace(prefix: prefix, name: name)
            guard !holds(namespace) else {
                settled.insert(ExactText(prefix))
                continue
            }
            // This tag gives the prefix another address: only another prefix can keep the attribute what it is.
            var number = numbers[ExactText(prefix)] ?? 0
            if number > 0 { namespace.prefix = prefix + String(number) }
            while (!holds(namespace) && settled.contains(ExactText(namespace.prefix)))
                || (number > 0 && names.contains(ExactText(namespace.prefix + ":" + local))) {
                number += 1
                namespace.prefix = prefix + String(number)
            }
            numbers[ExactText(prefix)] = number
            written[index].name = namespace.prefix + ":" + local
            names.insert(ExactText(written[index].name))
            if holds(namespace) { settled.insert(ExactText(namespace.prefix)) } else { add(namespace) }
        }
        // Once on the element that holds them rather than on each. Not the default namespace: it would take in known elements.
        for need in needs where !need.prefix.isEmpty && declared < XMLPreScan.maximumDeclarations
            && !settled.contains(ExactText(need.prefix)) && !holds(need) {
            add(need)
        }
        return Entered(attributes: written, added: written.count - attributes.count, changes: changes)
    }

    /// The declarations an unknown element needs on its own tag here.
    func missing(for element: UnknownXMLElement) -> [XMLAttribute] {
        guard !isEmpty || !element.namespaces.isEmpty else { return [] }
        var needs = element.namespaces.filter { !holds($0) }
        if let binding = self[""], !binding.name.isEmpty, !element.namespaces.contains(where: \.prefix.isEmpty),
           Self.hasNameWithoutNamespace(element.fragment) {
            needs.append(XMLNamespace(prefix: "", name: .none))
        }
        return needs.map { XMLAttribute(name: $0.prefix.isEmpty ? "xmlns" : "xmlns:" + $0.prefix, value: $0.name.address) }
    }

    /// Whether an element of `fragment` has neither a prefix nor a default namespace declared inside. Without recursion: a fragment
    /// is as deep as the file allows.
    private static func hasNameWithoutNamespace(_ fragment: XMLFragment) -> Bool {
        var pending = [fragment]
        while let next = pending.popLast() {
            if next.attributes.contains(where: { XMLNamespace.declaredPrefix($0.name)?.isEmpty == true }) { continue }
            if !next.name.utf8.contains(UInt8(ascii: ":")) { return true }
            for case .element(let child) in next.content { pending.append(child) }
        }
        return false
    }
}
