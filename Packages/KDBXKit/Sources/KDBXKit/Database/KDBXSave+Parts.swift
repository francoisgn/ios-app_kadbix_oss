// SPDX-License-Identifier: MPL-2.0
import Foundation

/// The KDBX 4 outer header (kdbx.html "Header"): the 12-byte preamble, then `id (UInt8) ‖ length (Int32) ‖ value`
/// fields in ascending ID order (KDBX-NOTES G5), the end field 0 last with the value `0D 0A 0D 0A` as KeePass writes it.
enum OuterHeaderWriter {
    static let endValue: [UInt8] = [0x0D, 0x0A, 0x0D, 0x0A]

    static func bytes(version: FormatVersion, settings: KDBXSaveSettings, fileSeed: [UInt8], iv: [UInt8]) -> [UInt8] {
        var bytes: [UInt8] = []
        bytes.appendLittleEndian(FileSignature.signature1)
        bytes.appendLittleEndian(FileSignature.signature2KDBX)
        bytes.appendLittleEndian(version.minor)
        bytes.appendLittleEndian(version.major)
        var compression: [UInt8] = []
        compression.appendLittleEndian(settings.compression.rawValue)
        var fields: [HeaderField] = [
            HeaderField(id: OuterHeader.FieldID.cipherID.rawValue, value: withUnsafeBytes(of: settings.cipherID.uuid) { Array($0) }),
            HeaderField(id: OuterHeader.FieldID.compression.rawValue, value: compression),
            HeaderField(id: OuterHeader.FieldID.masterSeed.rawValue, value: fileSeed),
            HeaderField(id: OuterHeader.FieldID.encryptionIV.rawValue, value: iv),
            HeaderField(id: OuterHeader.FieldID.kdfParameters.rawValue, value: settings.kdfParameters.serialized())
        ]
        if let custom = settings.publicCustomData {
            fields.append(HeaderField(id: OuterHeader.FieldID.publicCustomData.rawValue, value: custom.serialized()))
        }
        // Stable: unknown fields with the same ID keep their file order.
        let ordered = (fields + settings.unknownOuterFields).enumerated()
            .sorted { ($0.element.id, $0.offset) < ($1.element.id, $1.offset) }.map(\.element)
        for field in ordered + [HeaderField(id: OuterHeader.FieldID.endOfHeader.rawValue, value: endValue)] {
            append(field, to: &bytes)
        }
        return bytes
    }

    static func append(_ field: HeaderField, to bytes: inout [UInt8]) {
        bytes.append(field.id)
        bytes.appendLittleEndian(Int32(field.value.count))
        bytes += field.value
    }
}

/// The KDBX 4 inner header (kdbx.html "Inner header"): stream ID 3 (ChaCha20, what KeePass writes, KDBX-NOTES G19),
/// a 64-byte key, the binaries (flags byte then content) in pool order, unknown fields, the end field with no value.
enum InnerHeaderWriter {
    static let streamKeyLength = 64

    static func bytes(streamKey: [UInt8], binaries: [InnerBinary], unknown: [HeaderField]) -> [UInt8] {
        var streamID: [UInt8] = []
        streamID.appendLittleEndian(InnerRandomStream.Algorithm.chaCha20.rawValue)
        // Each field takes its ID (1 byte), its length (4) and its value: the exact size, so the key never moves.
        let framing = 5
        let count = 3 * framing + streamID.count + streamKey.count
            + binaries.reduce(0) { $0 + framing + 1 + $1.content.count } + unknown.reduce(0) { $0 + framing + $1.value.count }
        return [UInt8](secretCount: count) { bytes in
            OuterHeaderWriter.append(HeaderField(id: InnerHeader.FieldID.innerRandomStreamID.rawValue, value: streamID), to: &bytes)
            OuterHeaderWriter.append(HeaderField(id: InnerHeader.FieldID.innerRandomStreamKey.rawValue, value: streamKey), to: &bytes)
            for binary in binaries {
                var value = [binary.flags] + binary.content
                OuterHeaderWriter.append(HeaderField(id: InnerHeader.FieldID.binary.rawValue, value: value), to: &bytes)
                PlatformCrypto.zeroize(&value)
            }
            for field in unknown { OuterHeaderWriter.append(field, to: &bytes) }
            OuterHeaderWriter.append(HeaderField(id: InnerHeader.FieldID.endOfHeader.rawValue, value: []), to: &bytes)
        }
    }
}

extension Database {
    /// True when the document uses an item KeePass writes only in 4.1 (kdbx_4.1.html, KDBX-NOTES G8): a tagged group,
    /// a disabled quality check, a named or timestamped custom icon, a timestamped custom data item.
    /// `PreviousParentGroup` alone does not count.
    /// Walks the tree with an explicit stack: callable on any thread, whatever the depth.
    var usesKDBX41Features: Bool {
        if meta.customIcons.contains(where: { !($0.name ?? "").isEmpty || $0.lastModificationTime != nil })
            || Self.timestamped(meta.customData) {
            return true
        }
        var groups = [root]
        var entries: [Entry] = []
        while let group = groups.popLast() {
            if !group.tags.isEmpty || Self.timestamped(group.customData) { return true }
            groups += group.groups
            entries += group.entries
            while let entry = entries.popLast() {
                if entry.qualityCheck == false || Self.timestamped(entry.customData) { return true }
                entries += entry.history
            }
        }
        return false
    }

    /// True when the next save writes 4.1 (`KDBXDatabase.outputVersion`, KDBX-NOTES G8): the file was 4.1 (or newer,
    /// which a save refuses) or a 4.1 feature is used now. Walks the tree.
    var writesKDBX41: Bool {
        formatVersion >= FormatVersion(major: 4, minor: 1) || usesKDBX41Features
    }

    private static func timestamped(_ items: [CustomDataItem]) -> Bool {
        items.contains { $0.lastModificationTime != nil }
    }

    /// The XML depth of the group tree, counted without recursion: `KeePassFile/Root/Group` and one level per group
    /// below. Unknown fragments and entries add levels the read-back limit bounds.
    var groupXMLDepth: Int {
        var deepest = 0
        var pending: [(Group, Int)] = [(root, 3)]
        while let (group, depth) = pending.popLast() {
            deepest = max(deepest, depth)
            pending += group.groups.map { ($0, depth + 1) }
        }
        return deepest
    }

    /// Compacts the pool of a save's own copy (KDBX-NOTES G6): drops each binary an edit released that nothing (entry,
    /// history item) refers to now, merges identical binaries (same flags, same content) and renumbers the references.
    /// A binary unreferenced when read and never released stays; a dangling reference keeps its distance past the end of
    /// the pool; a negative one is left as is.
    mutating func compactPool() {
        var dropped = releasedBinaries.filter { binaries.indices.contains($0) }
        releasedBinaries = []
        if !dropped.isEmpty {
            Self.forEachGroup(root) { group in dropped.subtract(Self.binaryRefs(group.entries)) }
        }
        var pool: [InnerBinary] = []
        var byDigest: [[UInt8]: [Int]] = [:]
        // A dropped binary maps nowhere: nothing refers to it.
        var mapping: [Int] = []
        for (index, binary) in binaries.enumerated() {
            if dropped.contains(index) {
                mapping.append(-1)
                continue
            }
            let content = binary.content
            var input = [binary.flags] + content
            let digest = PlatformCrypto.sha256(input)
            PlatformCrypto.zeroize(&input)
            let match = byDigest[digest, default: []].first { pool[$0].flags == binary.flags && pool[$0].content == content }
            if let match {
                mapping.append(match)
            } else {
                byDigest[digest, default: []].append(pool.count)
                mapping.append(pool.count)
                pool.append(binary)
            }
        }
        guard pool.count < binaries.count else { return }
        let oldCount = binaries.count, newCount = pool.count
        let remap: (Int) -> Int = { ref in
            if ref < 0 { return ref }
            return ref < oldCount ? mapping[ref] : newCount + (ref - oldCount)
        }
        binaries = pool
        Self.remap(&root, remap)
    }

    private static func remap(_ group: inout Group, _ transform: (Int) -> Int) {
        for index in group.entries.indices { remap(&group.entries[index], transform) }
        for index in group.groups.indices { remap(&group.groups[index], transform) }
    }

    private static func remap(_ entry: inout Entry, _ transform: (Int) -> Int) {
        for index in entry.binaries.indices { entry.binaries[index].ref = transform(entry.binaries[index].ref) }
        for index in entry.history.indices { remap(&entry.history[index], transform) }
    }
}
