// SPDX-License-Identifier: MPL-2.0
import Foundation

// What a merge compares. Two versions hold the same content when the user sees the same thing: an app that saves a file
// spells out defaults, sorts, protects or cleans values nobody edited (docs/lots/LOT-015-round-trip.md, "Intended
// differences"), and that is not an edit (KDBX-NOTES G35).

/// A time as a merge compares it: an absent one is before all others.
struct MergeTime: Hashable, Comparable {
    private let seconds: Int64

    init(_ time: KDBXTimestamp?) { seconds = time?.secondsSinceYearOne ?? .min }

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.seconds < rhs.seconds }

    /// `now`, or one second after this time when the clock that wrote it was ahead: what replaces a version is later than it,
    /// for the apps that only look at the time.
    func next(now: KDBXTimestamp) -> KDBXTimestamp {
        let (after, overflow) = seconds.addingReportingOverflow(1)
        return KDBXTimestamp(secondsSinceYearOne: max(now.secondsSinceYearOne, overflow ? .max : after))
    }
}

/// One version of an entry: when, and what.
struct MergeVersion: Hashable {
    let time: MergeTime
    let content: [UInt8]
}

/// Digests the contents of one database, whose pool it resolves once.
struct MergeDigester {
    /// SHA-256 of each pool binary's content.
    let pool: [[UInt8]]

    init(_ database: Database) { pool = database.binaries.map { PlatformCrypto.sha256($0.content) } }

    /// What the user sees in an entry. Left out: UUID, place, history, creation, access and modification times, usage, the
    /// protection flags, unknown XML.
    func content(of entry: Entry) -> [UInt8] {
        var writer = CanonicalWriter()
        for index in entry.fieldsByKey {
            let field = entry.fields[index]
            var value = Self.normalized(field.value)
            defer { PlatformCrypto.zeroize(&value) }
            // KeePassXC adds the standard fields an entry does not have, empty.
            if value.isEmpty, Self.standardKeys.contains(field.key) { continue }
            writer.int(1)
            writer.text(field.key)
            writer.data(value)
        }
        writer.int(0)
        let attachments = entry.binaries.map { binary in
            Array(binary.key.utf8) + [0] + (pool.indices.contains(binary.ref) ? pool[binary.ref] : [])
        }
        writer.int(attachments.count)
        for attachment in attachments.sorted(by: { $0.lexicographicallyPrecedes($1) }) { writer.data(attachment) }
        icon(entry.iconID, custom: entry.customIconUUID, standard: 0, into: &writer)
        expiry(entry.times, into: &writer)
        writer.text(entry.foregroundColor)
        writer.text(entry.backgroundColor)
        writer.text(entry.overrideURL)
        writer.bool(entry.qualityCheck ?? true)
        writer.tags(entry.tagList)
        writer.customData(entry.customData)
        let autoType = entry.autoType ?? AutoType()
        writer.bool(autoType.enabled ?? true)
        writer.int(Int(autoType.dataTransferObfuscation ?? 0))
        writer.text(autoType.defaultSequence)
        for association in autoType.associations {
            writer.text(association.window)
            writer.text(association.keystrokeSequence)
        }
        return writer.finish()
    }

    /// What the user sees in a group, without what it holds. Left out: UUID, place, times but the expiry, usage, what is
    /// unfolded or scrolled to, unknown XML.
    func content(of group: Group) -> [UInt8] {
        var writer = CanonicalWriter()
        writer.text(group.name)
        writer.data(Self.normalized(.plain(group.notes)))
        icon(group.iconID, custom: group.customIconUUID, standard: 48, into: &writer)
        expiry(group.times, into: &writer)
        writer.text(group.defaultAutoTypeSequence)
        for setting in [group.enableAutoType ?? .inherit, group.enableSearching ?? .inherit] {
            writer.int(setting == .inherit ? 0 : setting == .enabled ? 1 : 2)
        }
        writer.tags(group.tagList)
        writer.customData(group.customData)
        return writer.finish()
    }

    /// A history item as a version. A history of its own (the reader keeps it, the XSD has none) counts, without recursion.
    func version(ofItem item: Entry) -> MergeVersion {
        let time = MergeTime(item.times?.lastModification)
        guard !item.history.isEmpty else { return MergeVersion(time: time, content: content(of: item)) }
        var writer = CanonicalWriter()
        var pending = [(item: item, depth: 0)]
        while let (item, depth) = pending.popLast() {
            writer.int(depth)
            writer.data(content(of: item))
            pending += item.history.reversed().map { ($0, depth + 1) }
        }
        return MergeVersion(time: time, content: writer.finish())
    }

    private static let standardKeys: Set = ["Title", "UserName", "Password", "URL", "Notes"]

    /// The value's bytes; for a value in clear, line endings as line feeds and nothing when it is only white space, as
    /// other apps save it (KDBX-NOTES G32, G33).
    private static func normalized(_ value: EntryValue) -> [UInt8] {
        let bytes = value.bytes
        guard !value.isProtected else { return bytes }
        let feed = UInt8(ascii: "\n"), carriage = UInt8(ascii: "\r")
        if bytes.allSatisfy({ $0 == 0x20 || $0 == 0x09 || $0 == feed || $0 == carriage }) { return [] }
        guard bytes.contains(carriage) else { return bytes }
        var result: [UInt8] = []
        result.reserveCapacity(bytes.count)
        for (index, byte) in bytes.enumerated() {
            if byte == feed, index > 0, bytes[index - 1] == carriage { continue }
            result.append(byte == carriage ? feed : byte)
        }
        return result
    }

    /// The custom icon when there is one (`IconID` then means nothing, XSD), else the standard icon. Not the image: another
    /// image under the same UUID is a change of the icon (`MergeSetting.icon`), not of what shows it.
    private func icon(_ id: Int32?, custom: UUID?, standard: Int32, into writer: inout CanonicalWriter) {
        if let custom, custom != zeroUUID {
            writer.int(1)
            writer.uuid(custom)
        } else {
            writer.int(0)
            writer.int(Int(id ?? standard))
        }
    }

    /// The expiry time means something only when the object expires.
    private func expiry(_ times: Times?, into writer: inout CanonicalWriter) {
        writer.optional(times?.expires == true ? times?.expiry?.secondsSinceYearOne ?? 0 : nil)
    }
}

extension UnknownXML {
    /// Unknown content of both versions: an app that does not know it drops it when it saves, so what one side lacks
    /// altogether stays; changed on one side since `base`, that side's; otherwise mine, and what only theirs has.
    static func merged(mine: UnknownXML, theirs: UnknownXML, base: UnknownXML?) -> UnknownXML {
        if theirs.isEmpty { return mine }
        if mine.isEmpty { return theirs }
        let known = mine.digests, new = theirs.digests
        if known == new { return mine }
        if let base = base?.digests {
            if base == known { return theirs }
            if base == new { return mine }
        }
        var merged = mine
        merged.elements += theirs.elements.filter { !known.contains(Self.digest($0)) }
        merged.attributes += theirs.attributes.filter { !known.contains(Self.digest($0)) }
        return merged
    }

    private var digests: Set<[UInt8]> { Set(elements.map(Self.digest) + attributes.map(Self.digest)) }

    private static func digest(_ attribute: UnknownXMLAttribute) -> [UInt8] {
        var writer = CanonicalWriter()
        writer.int(0)
        for text in [attribute.element, attribute.name, attribute.value] { writer.text(text) }
        return writer.finish()
    }

    /// Without recursion: a fragment is as deep as the file allows.
    private static func digest(_ element: UnknownXMLElement) -> [UInt8] {
        var writer = CanonicalWriter()
        writer.int(1)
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
