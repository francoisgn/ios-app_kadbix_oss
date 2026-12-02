// SPDX-License-Identifier: MPL-2.0

/// Little-endian cursor over bytes; every read checks the remaining length first and returns nil when it is short.
///
/// KDBX integers are little-endian (docs/specs/README.md §1.2). Offsets are relative to the collection's start index,
/// so a `Data` or `ArraySlice` that does not start at 0 reads the same way.
struct ByteReader<Bytes: RandomAccessCollection<UInt8>> where Bytes.Index == Int {
    private let bytes: Bytes
    /// Bytes consumed so far, from the start of the collection.
    private(set) var offset = 0

    init(_ bytes: Bytes) {
        self.bytes = bytes
    }

    /// Bytes left to read.
    var remaining: Int { bytes.count - offset }

    /// Reads a little-endian integer of `T`'s width (at most 64 bits), or nil when fewer bytes remain.
    mutating func read<T: FixedWidthInteger>(_: T.Type) -> T? {
        let width = T.bitWidth / 8
        guard width <= remaining else { return nil }
        let start = bytes.startIndex + offset
        var value: UInt64 = 0
        for index in 0..<width {
            value |= UInt64(bytes[start + index]) << (8 * index)
        }
        offset += width
        return T(truncatingIfNeeded: value)
    }

    /// Skips `count` bytes and returns their indices in the collection (no copy), or nil when `count` is negative or
    /// more than remain.
    mutating func readRange(_ count: Int) -> Range<Int>? {
        guard count >= 0, count <= remaining else { return nil }
        let start = bytes.startIndex + offset
        offset += count
        return start..<(start + count)
    }

    /// Reads `count` bytes, or nil when `count` is negative or more than remain (checked before allocating).
    mutating func readBytes(_ count: Int) -> [UInt8]? {
        guard count >= 0, count <= remaining else { return nil }
        let start = bytes.startIndex + offset
        offset += count
        return Array(bytes[start..<(start + count)])
    }
}

extension [UInt8] {
    /// Appends `value` in little-endian byte order (docs/specs/README.md §1.2).
    mutating func appendLittleEndian<T: FixedWidthInteger>(_ value: T) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }
}

extension FixedWidthInteger {
    /// Decodes a value stored in exactly `bitWidth / 8` little-endian bytes (at most 64 bits); nil for any other count.
    init?(littleEndianBytes bytes: [UInt8]) {
        var reader = ByteReader(bytes)
        guard bytes.count == Self.bitWidth / 8, let value = reader.read(Self.self) else { return nil }
        self = value
    }
}
