// SPDX-License-Identifier: MPL-2.0
import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// The reader's side of the namespaces of unknown content (KDBX-NOTES G42): follows the declarations of the document, and notes
/// those that each unknown element takes from outside itself.
struct XMLNamespaceTracker {
    /// The declarations in force.
    private var scope = XMLNamespaceScope()
    /// What they replaced, with the depth of the element that declares each, outermost first.
    private var replaced: [(depth: Int, change: XMLNamespaceScope.Change)] = []
    /// Whether a prefix that nothing declares was met.
    private(set) var hasUndeclaredPrefix = false
    /// The depth of the outermost open unknown element, and what it uses from outside, by prefix.
    private var depth = 0
    private var needs: [ExactText: XMLNamespaceName] = [:]
    /// The placeholders given so far, by prefix.
    private var placeholders: [ExactText: XMLNamespaceName] = [:]

    /// Puts the declarations of a start tag in force, `depth` elements being open around it; false when it has none.
    mutating func declare(_ attributes: [String: String], depth: Int) -> Bool {
        let count = replaced.count
        for (name, value) in attributes {
            guard let prefix = XMLNamespace.declaredPrefix(name) else { continue }
            replaced.append((depth, scope.declare(XMLNamespace(prefix: prefix, name: XMLNamespaceName(value)), depth: depth)))
        }
        return replaced.count > count
    }

    /// The element with `depth` elements open around it ends; whether declarations are left.
    mutating func leave(depth: Int) -> Bool {
        while let last = replaced.last, last.depth >= depth {
            scope.restore([last.change])
            replaced.removeLast()
        }
        return !replaced.isEmpty
    }

    /// The namespace of an attribute's prefix; nil when it has none, or is a declaration.
    mutating func name(ofAttribute name: String) -> XMLNamespaceName? {
        let prefix = XMLNamespace.split(name).prefix
        return prefix.isEmpty || XMLNamespace.isReserved(prefix) ? nil : binding(prefix).name
    }

    /// Unknown content starts at this element, directly under modelled content, with `depth` elements open around it.
    mutating func startUnknown(_ name: String, attributes: [String: String], depth: Int) {
        self.depth = depth
        use(name, attributes: attributes)
    }

    /// Notes what the names of one unknown element take from outside the outermost one.
    mutating func use(_ name: String, attributes: [String: String]) {
        let prefix = XMLNamespace.split(name).prefix
        if !prefix.isEmpty {
            use(prefix)
        } else if let binding = scope[""], !binding.name.isEmpty, binding.depth < depth {
            needs[ExactText("")] = binding.name
        }
        for name in attributes.keys {
            let prefix = XMLNamespace.split(name).prefix
            if !prefix.isEmpty { use(prefix) }
        }
    }

    private mutating func use(_ prefix: String) {
        guard !XMLNamespace.isReserved(prefix) else { return }
        let binding = binding(prefix)
        if binding.depth < depth { needs[ExactText(prefix)] = binding.name }
    }

    /// The outermost unknown element ends: what it uses from outside, sorted by prefix.
    mutating func endUnknown() -> [XMLNamespace] {
        guard !needs.isEmpty else { return [] }
        defer { needs = [:] }
        return needs.map { XMLNamespace(prefix: $0.key.text, name: $0.value) }
            .sorted { $0.prefix.utf8.lexicographicallyPrecedes($1.prefix.utf8) }
    }

    /// What `prefix` stands for here; a prefix that nothing declares gets a placeholder, as if declared around the document.
    private mutating func binding(_ prefix: String) -> XMLNamespaceScope.Binding {
        if let binding = scope[prefix] { return binding }
        hasUndeclaredPrefix = true
        let key = ExactText(prefix)
        let name = placeholders[key] ?? XMLNamespaceName(XMLNamespace.placeholder(for: prefix))
        placeholders[key] = name
        return .init(name: name, depth: -1)
    }

    /// libxml2 reports a name that breaks Namespaces in XML and reads on; Foundation passes that on as an error on Linux and not
    /// on Apple platforms. The document is well-formed XML, so it opens on both, and all its elements, attributes and texts are
    /// kept. Not so a declaration that the specification forbids (§3, §5: no address for a prefix, or the reserved names of `xml`
    /// and `xmlns`; code 200): libxml2 leaves it out of what it reports, and its prefix is then one that nothing declares. Prefixes
    /// are checked by the reader (`refusesUndeclaredPrefixes`). Codes: libxml2 `xmlParserErrors`, `XML_WAR_NS_URI` (99),
    /// `XML_WAR_NS_URI_RELATIVE` (100), `XML_NS_ERR_XML_NAMESPACE` (200) to `XML_NS_ERR_COLON` (205), given unchanged by
    /// `XMLParser`.
    static func isNamespaceError(_ error: any Error) -> Bool {
        let error = error as NSError
        return error.domain == XMLParser.errorDomain && (error.code == 99 || error.code == 100 || (200...205).contains(error.code))
    }
}
