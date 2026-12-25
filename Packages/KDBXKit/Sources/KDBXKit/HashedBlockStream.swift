// SPDX-License-Identifier: MPL-2.0

/// Why the hashed block stream inside a KDBX 3.1 payload is refused. `blockIndex` is the zero-based index of the block.
///
/// The block hash is unkeyed (derived G1.4): it detects damage, not tampering. The key was proven before the stream is
/// read (stream start bytes, KDBX-NOTES G1), so these errors mean a damaged file, never a wrong key.
public enum HashedBlockStreamError: Error, Equatable, Sendable {
    /// The bytes end inside block i (its index, hash, size or data).
    case truncated(blockIndex: UInt64)
    /// Block i stores another index: blocks were reordered, dropped or damaged.
    case unexpectedIndex(expected: UInt64, found: UInt32)
    /// Block i declares a negative Int32 size.
    case negativeBlockSize(blockIndex: UInt64)
    /// Block i's SHA-256 does not match its data, or the final empty block's hash field is not all zeros.
    case hashMismatch(blockIndex: UInt64)
    /// The bytes end after block i - 1 without the empty block that closes the stream.
    case missingFinalBlock(blockIndex: UInt64)
    /// Bytes follow the final empty block: no hash covers them (same rule as KDBX-NOTES G17 for KDBX 4).
    case trailingBytes
    /// The caller asked to stop (`shouldCancel`, asked before each block).
    case cancelled
}

/// The KDBX 3.1 hashed block stream, the plaintext after the 32 stream start bytes (docs/specs/README.md §1.8:
/// "a data block was authenticated by verifying a SHA-256 hash of the block after decrypting it", no layout given).
///
/// Layout, derived fact docs/specs/derived/KEEFORGE-132966f.md §G1.4, confirmed black-box on the KeePassXC 2.7.6 files
/// (KDBX-NOTES G1): block = `UInt32 LE index ‖ SHA-256(data) ‖ Int32 LE size ‖ data`, indices 0, 1, 2… in order;
/// the stream ends with a block of size 0 whose hash field is 32 zero bytes.
enum HashedBlockStream {
    /// Bytes of the index, hash and size fields before each block's data.
    static let framingLength = 40
    static let hashLength = 32

    /// The concatenated data of every block, each block's hash checked in constant time before its bytes are kept.
    ///
    /// Hostile input: a size is checked against the bytes that remain before anything is read, so nothing is
    /// allocated from an unchecked length and the output never exceeds the input. `shouldCancel` is asked before each
    /// block. The output is the (possibly compressed) XML: reserved for the input's size, so it never moves, and wiped
    /// when the stream is refused; otherwise the caller wipes it.
    static func decode<Bytes: RandomAccessCollection<UInt8>>(
        _ bytes: Bytes, shouldCancel: () -> Bool = { false }
    ) throws(HashedBlockStreamError) -> [UInt8] where Bytes.Index == Int {
        var reader = ByteReader(bytes)
        var output = [UInt8]()
        output.reserveCapacity(bytes.count)
        var isComplete = false
        defer { if !isComplete { PlatformCrypto.zeroize(&output) } }
        var index: UInt64 = 0
        while true {
            if shouldCancel() { throw .cancelled }
            guard reader.remaining > 0 else { throw .missingFinalBlock(blockIndex: index) }
            let (storedHash, range) = try readBlock(from: &reader, index: index)
            if range.isEmpty {
                // Derived G1.4: the final block's hash field is zeros, not SHA-256 of the empty string.
                guard PlatformCrypto.constantTimeEqual(storedHash, [UInt8](repeating: 0, count: hashLength)) else {
                    throw .hashMismatch(blockIndex: index)
                }
                break
            }
            var block = Array(bytes[range])
            defer { PlatformCrypto.zeroize(&block) }
            guard PlatformCrypto.constantTimeEqual(PlatformCrypto.sha256(block), storedHash) else {
                throw .hashMismatch(blockIndex: index)
            }
            output.append(contentsOf: block)
            // Cannot overflow: every block takes at least 40 input bytes.
            index += 1
        }
        guard reader.remaining == 0 else { throw .trailingBytes }
        isComplete = true
        return output
    }

    /// Reads block `index`'s framing and skips its data: the stored hash and where the data lies. The size is checked
    /// against the remaining bytes before anything is read.
    private static func readBlock<Bytes>(
        from reader: inout ByteReader<Bytes>, index: UInt64
    ) throws(HashedBlockStreamError) -> (hash: [UInt8], data: Range<Int>) {
        guard let storedIndex = reader.read(UInt32.self), let storedHash = reader.readBytes(hashLength),
              let size = reader.read(Int32.self) else {
            throw .truncated(blockIndex: index)
        }
        guard UInt64(storedIndex) == index else { throw .unexpectedIndex(expected: index, found: storedIndex) }
        guard size >= 0 else { throw .negativeBlockSize(blockIndex: index) }
        guard let range = reader.readRange(Int(size)) else { throw .truncated(blockIndex: index) }
        return (storedHash, range)
    }
}
