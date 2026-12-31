// SPDX-License-Identifier: MPL-2.0
import Foundation

// The canonical digest of an entry (#240, #185 §5): SHA-256 over a canonical serialisation of what the user sees in an
// entry, so an import can prove that the re-read vault holds what the source held (epic #239 decision 5). Model:
// XSD `TEntry` (https://keepass.info/help/download/KDBX_XML.xsd, docs/specs/README.md §1.4). Canonical choices (our
// own, KDBX-NOTES G28): string fields sorted by key, attachments by name then content hash, tags as a sorted set,
// custom data by key; a custom icon by its image, not its UUID (an import may give it a new UUID); attachments by
// content, not pool index. Left out: where the entry is (`PreviousParentGroup`, `Times/LocationChanged`), unknown XML,
// and the UUID when the caller asks (an import may give a colliding entry a new UUID, epic #239 decision 4).

/// A part of an entry the canonical digest covers; a mismatch names the parts that differ.
public enum EntryDigestFamily: String, CaseIterable, Sendable, Hashable {
    /// The entry's UUID (left out by `includingUUID: false`).
    case uuid
    /// Every `String`: key, protection flag and value, protected values in clear.
    case strings
    /// Every `Binary`: name, protection flag and SHA-256 of the content.
    case attachments
    /// The history items, in order, each digested as an entry.
    case history
    /// `IconID` and the custom icon's image.
    case icon
    /// `Tags`, as a set.
    case tags
    /// `Times`, except `LocationChanged`.
    case times
    /// `AutoType`: enabled, obfuscation, default sequence, associations in order.
    case autoType
    /// `CustomData` items, by key.
    case customData
    /// `ForegroundColor`, `BackgroundColor`, `OverrideURL`, `QualityCheck`.
    case properties
}

/// The canonical digest of an entry: one SHA-256 per family, and one over them all.
public struct EntryDigest: Hashable, Sendable {
    /// SHA-256 over the families' digests, in `EntryDigestFamily.allCases` order.
    public let bytes: [UInt8]
    /// Each covered family's SHA-256.
    public let families: [EntryDigestFamily: [UInt8]]

    init(families: [EntryDigestFamily: [UInt8]]) {
        self.families = families
        var all: [UInt8] = []
        for family in EntryDigestFamily.allCases {
            guard let digest = families[family] else { continue }
            all.append(UInt8(truncatingIfNeeded: family.ordinal))
            all += digest
        }
        bytes = PlatformCrypto.sha256(all)
    }

    /// The families whose digests differ, in `allCases` order; a family covered on one side only differs.
    public func differences(from other: EntryDigest) -> [EntryDigestFamily] {
        EntryDigestFamily.allCases.filter { families[$0] != other.families[$0] }
    }
}

extension EntryDigestFamily {
    var ordinal: Int { Self.allCases.firstIndex(of: self) ?? 0 }
}

extension Database {
    /// The canonical digest of `entry`, whose attachments and custom icon this database's pool and `Meta/CustomIcons`
    /// resolve. `includingUUID: false` leaves out the entry's UUID and its history items' UUIDs.
    public func digest(of entry: Entry, includingUUID: Bool = true) -> EntryDigest {
        let icons = Dictionary(meta.customIcons.map { ($0.uuid, $0.data) }, uniquingKeysWith: { first, _ in first })
        let resolver = DigestResolver(pool: binaries, icons: icons)
        var families = resolver.families(of: entry, includingUUID: includingUUID)
        // The history: every item at any depth (the reader keeps a history item's own history), in document order,
        // each with its depth and its own families; without recursion (lesson: no recursion on file-controlled depth).
        var history = CanonicalWriter()
        var pending: [(item: Entry, depth: Int)] = entry.history.reversed().map { ($0, 1) }
        while let (item, depth) = pending.popLast() {
            history.int(depth)
            let itemFamilies = resolver.families(of: item, includingUUID: includingUUID)
            for family in EntryDigestFamily.allCases {
                guard let digest = itemFamilies[family] else { continue }
                history.int(family.ordinal)
                history.data(digest)
            }
            pending += item.history.reversed().map { ($0, depth + 1) }
        }
        families[.history] = history.finish()
        return EntryDigest(families: families)
    }

    /// The digest of the fields a flat source (CSV, text) maps, for its verification (#240): each `(key, value)` pair,
    /// values as UTF-8 bytes whatever their protection, sorted. With `keys`, only the fields with those keys count.
    public static func flatDigest(of fields: [EntryField], keys: Set<String>? = nil) -> [UInt8] {
        var pairs = fields.filter { keys?.contains($0.key) ?? true }.map { (key: Array($0.key.utf8), value: $0.value.bytes) }
        pairs.sort { $0.key == $1.key ? $0.value.lexicographicallyPrecedes($1.value) : $0.key.lexicographicallyPrecedes($1.key) }
        var writer = CanonicalWriter()
        writer.int(pairs.count)
        for index in pairs.indices {
            writer.data(pairs[index].key)
            writer.data(pairs[index].value)
            PlatformCrypto.zeroize(&pairs[index].value)
        }
        return writer.finish()
    }
}

extension EntryValue {
    /// The value's bytes: UTF-8 for plain text, the stored bytes when protected. A copy: the caller wipes it.
    var bytes: [UInt8] {
        switch self {
        case .plain(let text): Array(text.utf8)
        case .protected(let secret): secret.bytes
        }
    }
}

extension Entry {
    /// The indexes of the fields sorted by key; a malformed file can repeat a key: those keep document order.
    var fieldsByKey: [Int] {
        fields.indices.sorted {
            let lhs = Array(fields[$0].key.utf8), rhs = Array(fields[$1].key.utf8)
            return lhs == rhs ? $0 < $1 : lhs.lexicographicallyPrecedes(rhs)
        }
    }
}

/// Resolves an entry's references (pool, custom icons) while it digests each family but the history.
private struct DigestResolver {
    let pool: [InnerBinary]
    let icons: [UUID: [UInt8]]

    func families(of entry: Entry, includingUUID: Bool) -> [EntryDigestFamily: [UInt8]] {
        var families: [EntryDigestFamily: [UInt8]] = [
            .strings: strings(entry), .attachments: attachments(entry), .icon: icon(entry), .tags: tags(entry),
            .times: times(entry.times), .autoType: autoType(entry.autoType), .customData: customData(entry),
            .properties: properties(entry)
        ]
        if includingUUID {
            var writer = CanonicalWriter()
            writer.uuid(entry.uuid)
            families[.uuid] = writer.finish()
        }
        return families
    }

    private func strings(_ entry: Entry) -> [UInt8] {
        let order = entry.fieldsByKey
        var writer = CanonicalWriter()
        writer.int(order.count)
        for index in order {
            let field = entry.fields[index]
            writer.text(field.key)
            writer.bool(field.value.isProtected)
            var value = field.value.bytes
            writer.data(value)
            PlatformCrypto.zeroize(&value)
        }
        return writer.finish()
    }

    private func attachments(_ entry: Entry) -> [UInt8] {
        // Each attachment as (name, resolved, protection, SHA-256 of the content); sorted, so neither the pool index
        // nor the document order counts.
        var items: [[UInt8]] = entry.binaries.map { binary in
            var item = CanonicalWriter()
            item.text(binary.key)
            if pool.indices.contains(binary.ref) {
                item.int(1)
                item.bool(pool[binary.ref].protectInMemory)
                var content = pool[binary.ref].content
                item.data(PlatformCrypto.sha256(content))
                PlatformCrypto.zeroize(&content)
            } else {
                item.int(0) // dangling (KDBX-NOTES G25): no content to compare
            }
            return item.bytes
        }
        items.sort { $0.lexicographicallyPrecedes($1) }
        var writer = CanonicalWriter()
        writer.int(items.count)
        for item in items { writer.data(item) }
        return writer.finish()
    }

    private func icon(_ entry: Entry) -> [UInt8] {
        var writer = CanonicalWriter()
        writer.optional(entry.iconID.map(Int64.init))
        if let uuid = entry.customIconUUID, uuid != zeroUUID {
            if let data = icons[uuid] {
                writer.int(1)
                writer.data(PlatformCrypto.sha256(data))
            } else {
                writer.int(2) // dangling: names no icon
            }
        } else {
            writer.int(0) // none: absent or zero (XSD: overrides `IconID` when not zero)
        }
        return writer.finish()
    }

    private func tags(_ entry: Entry) -> [UInt8] {
        var writer = CanonicalWriter()
        writer.tags(entry.tagList)
        return writer.finish()
    }

    private func times(_ times: Times?) -> [UInt8] {
        var writer = CanonicalWriter()
        guard let times else {
            writer.int(0)
            return writer.finish()
        }
        writer.int(1)
        for time in [times.creation, times.lastModification, times.lastAccess, times.expiry] {
            writer.optional(time?.secondsSinceYearOne)
        }
        writer.optionalBool(times.expires)
        writer.optional(times.usageCount.map { Int64(bitPattern: $0) })
        return writer.finish()
    }

    private func autoType(_ autoType: AutoType?) -> [UInt8] {
        var writer = CanonicalWriter()
        guard let autoType else {
            writer.int(0)
            return writer.finish()
        }
        writer.int(1)
        writer.optionalBool(autoType.enabled)
        writer.optional(autoType.dataTransferObfuscation.map(Int64.init))
        writer.text(autoType.defaultSequence)
        writer.int(autoType.associations.count)
        for association in autoType.associations {
            writer.text(association.window)
            writer.text(association.keystrokeSequence)
        }
        return writer.finish()
    }

    private func customData(_ entry: Entry) -> [UInt8] {
        var writer = CanonicalWriter()
        writer.customData(entry.customData)
        return writer.finish()
    }

    private func properties(_ entry: Entry) -> [UInt8] {
        var writer = CanonicalWriter()
        writer.text(entry.foregroundColor)
        writer.text(entry.backgroundColor)
        writer.text(entry.overrideURL)
        writer.optionalBool(entry.qualityCheck)
        return writer.finish()
    }
}

/// An unambiguous byte serialisation: every number on 8 bytes big-endian, every byte string after its length, every
/// optional after a presence marker; so two different inputs never give the same bytes.
struct CanonicalWriter {
    /// Holds passwords in clear.
    private var buffer = SecretBuffer()
    var bytes: [UInt8] { buffer.bytes }

    mutating func int(_ value: Int) { int64(Int64(value)) }

    mutating func int64(_ value: Int64) {
        withUnsafeBytes(of: value.bigEndian) { buffer.append(contentsOf: $0) }
    }

    mutating func data(_ value: [UInt8]) {
        int(value.count)
        buffer.append(contentsOf: value)
    }

    mutating func text(_ value: String) { data(Array(value.utf8)) }

    mutating func bool(_ value: Bool) { int(value ? 1 : 0) }

    mutating func optional(_ value: Int64?) {
        guard let value else { return int(0) }
        int(1)
        int64(value)
    }

    // swiftlint:disable:next discouraged_optional_boolean
    mutating func optionalBool(_ value: Bool?) {
        int(value.map { $0 ? 2 : 1 } ?? 0)
    }

    mutating func uuid(_ value: UUID) {
        withUnsafeBytes(of: value.uuid) { buffer.append(contentsOf: $0) }
    }

    /// Tags as a sorted set.
    mutating func tags(_ list: [String]) {
        let tags = Set(list).map { Array($0.utf8) }.sorted { $0.lexicographicallyPrecedes($1) }
        int(tags.count)
        for tag in tags { data(tag) }
    }

    /// Custom data items sorted by key, then value.
    mutating func customData(_ list: [CustomDataItem]) {
        let items = list.map { (key: Array($0.key.utf8), value: Array($0.value.utf8)) }
            .sorted { $0.key == $1.key ? $0.value.lexicographicallyPrecedes($1.value) : $0.key.lexicographicallyPrecedes($1.key) }
        int(items.count)
        for item in items {
            data(item.key)
            data(item.value)
        }
    }

    /// The SHA-256 of what was written; the buffer, which may hold secrets, is wiped.
    mutating func finish() -> [UInt8] {
        defer { buffer.wipe() }
        return PlatformCrypto.sha256(buffer.bytes)
    }
}
