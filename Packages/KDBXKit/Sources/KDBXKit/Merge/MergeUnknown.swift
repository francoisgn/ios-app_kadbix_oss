// SPDX-License-Identifier: MPL-2.0
import Foundation

// Unknown XML of both versions, on every modelled object (KDBX-NOTES G4, G35): it is no edit the user sees, so it never asks
// and never decides which version is taken; the version taken gets what the other has. An object only one version has comes
// with its own.

extension UnknownXML {
    /// Takes in what `copies` of the same object have and this one, in the version taken, does not: the object of the other
    /// version, or several where a file repeats it, in one pass (merging them one by one costs the square of their number).
    /// Changed or removed on one side since `base`: as that side has it. Without a base, or changed on both: both sides'
    /// elements, and this side's value of an attribute, which has only one. Lacking on one side altogether is no removal: an app
    /// that does not know it dropped it.
    mutating func merge(_ copies: [UnknownXML], base: UnknownXML?) {
        guard copies.contains(where: { !$0.isEmpty }) else { return }
        let base = isEmpty ? nil : base
        mergeElements(copies.map(\.elements), base: base?.elements)
        mergeAttributes(copies.map(\.attributes), base: base?.attributes)
    }

    /// Occurrences count: the same element twice is not the same as once. Of several copies, the one that has it most.
    private mutating func mergeElements(_ copies: [[UnknownXMLElement]], base: [UnknownXMLElement]?) {
        func counts(_ digests: [[UInt8]]) -> [[UInt8]: Int] { digests.reduce(into: [:]) { $0[$1, default: 0] += 1 } }
        let digests = elements.map(Self.digest), others = copies.map { $0.map(Self.digest) }
        let own = counts(digests), before = base.map { counts($0.map(Self.digest)) }
        let new = others.reduce(into: [:]) { $0.merge(counts($1), uniquingKeysWith: max) }
        var placed: [[UInt8]: Int] = [:]
        elements = zip(elements + copies.joined(), digests + others.joined()).filter { _, digest in
            let (own, new) = (own[digest] ?? 0, new[digest] ?? 0)
            let count = Self.resolved(own, new, base: before.map { $0[digest] ?? 0 }, both: max(own, new))
            guard placed[digest, default: 0] < count else { return false }
            placed[digest, default: 0] += 1
            return true
        }.map(\.0)
    }

    /// One value for each name of each element, in its namespace: XML has no attribute twice (Namespaces in XML 1.0 §6.3), and
    /// such a file cannot be saved. When the two sides give one prefix two addresses, one declaration stays, that of the version
    /// taken unless only the other changed it; names keep their namespace all the same, since they carry it and the writer declares
    /// what is missing (KDBX-NOTES G42). A declaration is never removed: a text may use its prefix, which nothing here can see.
    private mutating func mergeAttributes(_ copies: [[UnknownXMLAttribute]], base: [UnknownXMLAttribute]?) {
        // The same name twice in one namespace on one tag is forbidden (§6.3) but opens: the prefix then tells them apart.
        var repeated = Set<[UInt8]>()
        for side in [attributes, base ?? []] + copies {
            var places = Set<[UInt8]>()
            for attribute in side where attribute.namespace != nil {
                let place = Self.place(attribute)
                if !places.insert(place).inserted { repeated.insert(place) }
            }
        }
        func place(_ attribute: UnknownXMLAttribute) -> [UInt8] {
            let place = Self.place(attribute)
            return repeated.contains(place) ? place + Array(attribute.name.utf8) : place
        }
        func byPlace(_ attributes: [UnknownXMLAttribute]) -> [[UInt8]: UnknownXMLAttribute] {
            Dictionary(attributes.map { (place($0), $0) }, uniquingKeysWith: { first, _ in first })
        }
        let other = copies.flatMap(\.self)
        let own = byPlace(attributes), new = byPlace(other), before = base.map(byPlace)
        var seen = Set<[UInt8]>()
        attributes = (attributes + other).compactMap { attribute in
            let place = place(attribute)
            guard seen.insert(place).inserted else { return nil }
            let isDeclaration = XMLNamespace.declaredPrefix(attribute.name) != nil
            // Presence and value say which side changed it, not the spelling of its prefix, which a save may change (G42).
            func value(_ side: [[UInt8]: UnknownXMLAttribute]) -> ExactText? { side[place].map { ExactText($0.value) } }
            var taken = own[place] ?? new[place]
            if let before {
                let (mine, theirs, old) = (value(own), value(new), value(before))
                if mine == theirs || theirs == old { taken = own[place] } else if mine == old { taken = new[place] }
            }
            return taken ?? (isDeclaration ? attribute : nil)
        }
    }

    private static func resolved<Value: Equatable>(_ own: Value, _ new: Value, base: Value?, both: Value) -> Value {
        guard let base else { return both }
        return own == base ? new : new == base ? own : both
    }

    /// Bytes, not `String`: two names that only Unicode takes as the same are two names in XML (no name holds a zero).
    /// With a namespace: that and the local name, whatever the prefix.
    private static func place(_ attribute: UnknownXMLAttribute) -> [UInt8] {
        let element = Array(attribute.element.utf8) + [0]
        guard let namespace = attribute.namespace else { return element + Array(attribute.name.utf8) }
        return element + Array(XMLNamespace.split(attribute.name).local.utf8) + [0] + namespace.fingerprint
    }

    /// Without recursion: a fragment is as deep as the file allows. The declarations its content takes from outside count as its
    /// own, so that the same content is the same wherever they are written (a save may move them, KDBX-NOTES G42).
    private static func digest(_ element: UnknownXMLElement) -> [UInt8] {
        var writer = CanonicalWriter()
        writer.text(element.container)
        var root = element.fragment
        let own = root.attributes.compactMap { attribute in
            XMLNamespace.declaredPrefix(attribute.name).map { XMLNamespace(prefix: $0, name: XMLNamespaceName(attribute.value)) }
        }
        root.attributes.removeAll { XMLNamespace.declaredPrefix($0.name) != nil }
        let namespaces = (own + element.namespaces).filter { !$0.name.isEmpty }
            .sorted { $0.prefix.utf8.lexicographicallyPrecedes($1.prefix.utf8) }
        writer.int(namespaces.count)
        for namespace in namespaces {
            writer.text(namespace.prefix)
            writer.data(namespace.name.fingerprint)
        }
        var pending: [XMLFragmentContent?] = [.element(root)]
        while let next = pending.popLast() {
            switch next {
            case .element(let fragment):
                writer.int(1)
                writer.text(fragment.name)
                writer.int(fragment.attributes.count)
                for attribute in fragment.attributes {
                    writer.text(attribute.name)
                    writer.text(attribute.value)
                }
                pending.append(nil)
                pending += fragment.content.reversed()
            case .text(let text):
                writer.int(2)
                writer.text(text)
            case .protectedText(let secret):
                writer.int(3)
                writer.data(secret.bytes)
            case nil:
                writer.int(4)
            }
        }
        return writer.finish()
    }
}

// MARK: Objects

/// A key and which one it is among the items that repeat it.
private struct RankedKey<Key: Hashable>: Hashable {
    let key: Key
    let rank: Int
}

private extension Array where Element: KeepsUnknownXML {
    var keepUnknown: Bool { contains { !$0.unknown.isEmpty } }

    /// Each item takes in the unknown content of its namesake in each of `copies`. Returns the items of `copies` that hold some
    /// and have no namesake here, each once.
    @discardableResult
    mutating func mergeUnknown<Key: Hashable>(from copies: [[Element]], base: [Element]?, by key: (Element) -> Key) -> [Element] {
        guard copies.contains(where: \.keepUnknown) else { return [] }
        func ranked(_ items: [Element]) -> [(key: RankedKey<Key>, item: Element)] {
            var seen: [Key: Int] = [:]
            return items.map { item in
                let key = key(item)
                defer { seen[key, default: 0] += 1 }
                return (RankedKey(key: key, rank: seen[key, default: 0]), item)
            }
        }
        let others = copies.flatMap(ranked).filter { !$0.item.unknown.isEmpty }
        var left = Dictionary(grouping: others, by: \.key).mapValues { $0.map(\.item) }
        let before = Dictionary(uniqueKeysWithValues: ranked(base ?? []).map { ($0.key, $0.item.unknown) })
        for (index, item) in ranked(self).enumerated() {
            guard let copies = left.removeValue(forKey: item.key) else { continue }
            self[index].unknown.merge(copies.map(\.unknown), base: before[item.key])
        }
        return others.compactMap { key, _ in
            guard let copies = left.removeValue(forKey: key), var item = copies.first else { return nil }
            item.unknown.merge(copies.dropFirst().map(\.unknown), base: nil)
            return item
        }
    }
}

private extension Optional where Wrapped: KeepsUnknownXML {
    /// An absent object means the same as `empty`: made when it has unknown content to hold.
    mutating func mergeUnknown(from copies: [Wrapped?], base: Wrapped?, orIn empty: Wrapped) {
        let unknown = copies.compactMap { $0?.unknown }.filter { !$0.isEmpty }
        guard !unknown.isEmpty else { return }
        var object = self ?? empty
        object.unknown.merge(unknown, base: base?.unknown)
        self = object
    }
}

extension Entry {
    /// Takes in the unknown content of `copies`, on the entry and on all it holds but its history.
    mutating func mergeUnknown(from copies: [Entry], base: Entry?) {
        unknown.merge(copies.map(\.unknown), base: base?.unknown)
        times.mergeUnknown(from: copies.map(\.times), base: base?.times, orIn: Times())
        let unpaired = fields.mergeUnknown(from: copies.map(\.fields), base: base?.fields, by: \.key)
        // An app that leaves an empty field out leaves out what it held too.
        fields += unpaired.filter(MergeDigester.isUnseen)
        binaries.mergeUnknown(from: copies.map(\.binaries), base: base?.binaries, by: \.key)
        customData.mergeUnknown(from: copies.map(\.customData), base: base?.customData, by: \.key)
        autoType.mergeUnknown(from: copies.map(\.autoType), base: base?.autoType, orIn: AutoType())
        autoType?.associations.mergeUnknown(
            from: copies.map { $0.autoType?.associations ?? [] }, base: base?.autoType?.associations, by: \.window)
    }

    /// Whether `mergeUnknown` would find something here.
    var keepsUnknown: Bool {
        !unknown.isEmpty || times?.unknown.isEmpty == false || fields.keepUnknown || binaries.keepUnknown || customData.keepUnknown
            || autoType?.unknown.isEmpty == false || autoType?.associations.keepUnknown == true
    }
}

extension Group {
    /// Takes in the unknown content of `other`, on the group and its custom data; not on what the group holds.
    mutating func mergeUnknown(from other: Group, base: Group?) {
        unknown.merge([other.unknown], base: base?.unknown)
        times.mergeUnknown(from: [other.times], base: base?.times, orIn: Times())
        customData.mergeUnknown(from: [other.customData], base: base?.customData, by: \.key)
    }
}

extension Meta {
    /// These settings with the unknown content of `other`, on all they hold.
    func mergingUnknown(from other: Meta, base: Meta?) -> Meta {
        var meta = self
        meta.unknown.merge([other.unknown], base: base?.unknown)
        meta.memoryProtection.mergeUnknown(from: [other.memoryProtection], base: base?.memoryProtection, orIn: MemoryProtection())
        meta.customData.mergeUnknown(from: [other.customData], base: base?.customData, by: \.key)
        meta.customIcons.mergeUnknown(from: [other.customIcons], base: base?.customIcons, by: \.uuid)
        return meta
    }
}
