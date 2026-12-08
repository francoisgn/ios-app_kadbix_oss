// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit

/// A canonical text of a model value, protected plaintext included, for equality in tests (the model types are not
/// `Equatable`: `SecretBytes` is a class, and `EntryField` hides its value from its mirror).
enum ModelDump {
    static func text(_ database: Database) -> String {
        // The format version and the pool are the file's, not the XML's.
        text(of: (database.meta, database.root, database.deletedObjects, database.unknown))
    }

    static func text(of value: EntryValue) -> String {
        switch value {
        case .plain(let plain): "plain(\(plain.debugDescription))"
        case .protected(let secret): "protected(\(text(of: secret)))"
        }
    }

    static func text(of value: Any) -> String {
        switch value {
        case let field as EntryField:
            return "Field(\(field.key)=\(text(of: field.value)) \(text(of: field.unknown)))"
        case let entryValue as EntryValue:
            return text(of: entryValue)
        case let secret as SecretBytes:
            return secret.bytes.map { String(format: "%02x", $0) }.joined()
        case let unknown as UnknownXML:
            // Across containers and elements the order says nothing (the writer follows the XSD order): sorted; within
            // a container the positions give it.
            let elements = unknown.elements.sorted { ($0.container, $0.position) < ($1.container, $1.position) }
            let attributes = unknown.attributes.sorted { ($0.element, $0.name) < ($1.element, $1.name) }
            return "Unknown(" + text(of: elements) + "," + text(of: attributes) + ")"
        case let uuid as UUID:
            return uuid.uuidString
        case let string as String:
            return string.debugDescription
        default:
            let mirror = Mirror(reflecting: value)
            if mirror.displayStyle == .optional {
                return mirror.children.first.map { text(of: $0.value) } ?? "nil"
            }
            if mirror.children.isEmpty { return "\(value)" }
            let children = mirror.children.map { ($0.label.map { $0 + ":" } ?? "") + text(of: $0.value) }
            return "\(mirror.subjectType)(" + children.joined(separator: ",") + ")"
        }
    }
}
