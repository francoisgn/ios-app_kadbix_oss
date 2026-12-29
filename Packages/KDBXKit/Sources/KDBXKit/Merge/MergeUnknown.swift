// SPDX-License-Identifier: MPL-2.0
import Foundation

// Unknown XML of both versions, on every modelled object (KDBX-NOTES G4, G35): it is no edit the user sees, so it never asks
// and never decides which version is taken; the version taken gets what the other has. An object only one version has comes
// with its own.

extension UnknownXML {
    /// Takes in what `other`, the same object in the other version, has and this one, in the version taken, does not. Changed or
    /// removed on one side since `base`: as that side has it. Without a base, or changed on both: both sides' elements, and
    /// this side's value of an attribute, which has only one. Lacking on one side altogether is no removal: an app that does
    /// not know it dropped it.
    mutating func merge(_ other: UnknownXML, base: UnknownXML?) {
        guard !other.isEmpty else { return }
        let base = isEmpty ? nil : base
        mergeElements(other.elements, base: base?.elements)
        mergeAttributes(other.attributes, base: base?.attributes)
    }

    /// Occurrences count: the same element twice is not the same as once.
    private mutating func mergeElements(_ other: [UnknownXMLElement], base: [UnknownXMLElement]?) {
        func counts(_ digests: [[UInt8]]) -> [[UInt8]: Int] { digests.reduce(into: [:]) { $0[$1, default: 0] += 1 } }
        let all = elements + other
        let digests = all.map(Self.digest)
        let own = counts(Array(digests.prefix(elements.count))), new = counts(Array(digests.dropFirst(elements.count)))
        let before = base.map { counts($0.map(Self.digest)) }
        var placed: [[UInt8]: Int] = [:]
        elements = zip(all, digests).filter { _, digest in
            let (own, new) = (own[digest] ?? 0, new[digest] ?? 0)
            let count = Self.resolved(own, new, base: before.map { $0[digest] ?? 0 }, both: max(own, new))
            guard placed[digest, default: 0] < count else { return false }
            placed[digest, default: 0] += 1
            return true
        }.map(\.0)
    }

    /// One value for each name of each element: XML has no attribute twice, and such a file cannot be saved.
    private mutating func mergeAttributes(_ other: [UnknownXMLAttribute], base: [UnknownXMLAttribute]?) {
        func byPlace(_ attributes: [UnknownXMLAttribute]) -> [[UInt8]: UnknownXMLAttribute] {
            Dictionary(attributes.map { (Self.place($0), $0) }, uniquingKeysWith: { first, _ in first })
        }
        let own = byPlace(attributes), new = byPlace(other), before = base.map(byPlace)
        var seen = Set<[UInt8]>()
        attributes = (attributes + other).compactMap { attribute in
            let place = Self.place(attribute)
            guard seen.insert(place).inserted else { return nil }
            return Self.resolved(own[place], new[place], base: before.map { $0[place] }, both: own[place] ?? new[place])
        }
    }

    private static func resolved<Value: Equatable>(_ own: Value, _ new: Value, base: Value?, both: Value) -> Value {
        guard let base else { return both }
        return own == base ? new : new == base ? own : both
    }

    /// Bytes, not `String`: two names that only Unicode takes as the same are two names in XML (no name holds a zero).
    private static func place(_ attribute: UnknownXMLAttribute) -> [UInt8] {
        Array(attribute.element.utf8) + [0] + Array(attribute.name.utf8)
    }

    /// Without recursion: a fragment is as deep as the file allows.
    private static func digest(_ element: UnknownXMLElement) -> [UInt8] {
        var writer = CanonicalWriter()
        writer.text(element.container)
        var pending: [XMLFragmentContent?] = [.element(element.fragment)]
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

    /// Each item takes in the unknown content of its namesake in `other`. Returns those of `other` that hold some and have no
    /// namesake here.
    @discardableResult
    mutating func mergeUnknown<Key: Hashable>(from other: [Element], base: [Element]?, by key: (Element) -> Key) -> [Element] {
        guard other.keepUnknown else { return [] }
        func ranked(_ items: [Element]) -> [(key: RankedKey<Key>, item: Element)] {
            var seen: [Key: Int] = [:]
            return items.map { item in
                let key = key(item)
                defer { seen[key, default: 0] += 1 }
                return (RankedKey(key: key, rank: seen[key, default: 0]), item)
            }
        }
        let others = ranked(other)
        var left = Dictionary(uniqueKeysWithValues: others.map { ($0.key, $0.item.unknown) })
        let before = Dictionary(uniqueKeysWithValues: ranked(base ?? []).map { ($0.key, $0.item.unknown) })
        for (index, item) in ranked(self).enumerated() {
            guard let unknown = left.removeValue(forKey: item.key) else { continue }
            self[index].unknown.merge(unknown, base: before[item.key])
        }
        return others.filter { left[$0.key]?.isEmpty == false }.map(\.item)
    }
}

private extension Optional where Wrapped: KeepsUnknownXML {
    /// An absent object means the same as `empty`: made when it has unknown content to hold.
    mutating func mergeUnknown(from other: Wrapped?, base: Wrapped?, orIn empty: Wrapped) {
        guard let other, !other.unknown.isEmpty else { return }
        var object = self ?? empty
        object.unknown.merge(other.unknown, base: base?.unknown)
        self = object
    }
}

extension Entry {
    /// Takes in the unknown content of `other`, on the entry and on all it holds but its history.
    mutating func mergeUnknown(from other: Entry, base: Entry?) {
        unknown.merge(other.unknown, base: base?.unknown)
        times.mergeUnknown(from: other.times, base: base?.times, orIn: Times())
        let unpaired = fields.mergeUnknown(from: other.fields, base: base?.fields, by: \.key)
        // An app that leaves an empty field out leaves out what it held too.
        fields += unpaired.filter(MergeDigester.isUnseen)
        binaries.mergeUnknown(from: other.binaries, base: base?.binaries, by: \.key)
        customData.mergeUnknown(from: other.customData, base: base?.customData, by: \.key)
        autoType.mergeUnknown(from: other.autoType, base: base?.autoType, orIn: AutoType())
        autoType?.associations.mergeUnknown(
            from: other.autoType?.associations ?? [], base: base?.autoType?.associations, by: \.window)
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
        unknown.merge(other.unknown, base: base?.unknown)
        times.mergeUnknown(from: other.times, base: base?.times, orIn: Times())
        customData.mergeUnknown(from: other.customData, base: base?.customData, by: \.key)
    }
}

extension Meta {
    /// These settings with the unknown content of `other`, on all they hold.
    func mergingUnknown(from other: Meta, base: Meta?) -> Meta {
        var meta = self
        meta.unknown.merge(other.unknown, base: base?.unknown)
        meta.memoryProtection.mergeUnknown(from: other.memoryProtection, base: base?.memoryProtection, orIn: MemoryProtection())
        meta.customData.mergeUnknown(from: other.customData, base: base?.customData, by: \.key)
        meta.customIcons.mergeUnknown(from: other.customIcons, base: base?.customIcons, by: \.uuid)
        return meta
    }
}
