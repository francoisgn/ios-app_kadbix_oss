// SPDX-License-Identifier: MPL-2.0

/// Why the HMAC block stream after a KDBX 4 header is refused. `blockIndex` is the zero-based index i of the block.
public enum HMACBlockStreamError: Error, Equatable, Sendable {
    /// The bytes end inside block i (its HMAC, its size or its data).
    case truncated(blockIndex: UInt64)
    /// Block i declares a negative Int32 size.
    case negativeBlockSize(blockIndex: UInt64)
    /// Block i's HMAC does not match: the file was changed or damaged (the key is already proven by the header HMAC).
    case authenticationFailed(blockIndex: UInt64)
    /// The bytes end after block i - 1 without the empty block that closes the stream.
    case missingFinalBlock(blockIndex: UInt64)
    /// Bytes follow the final empty block: they are authenticated by nothing and could not be written back.
    case trailingBytes
    /// The caller asked to stop (`shouldCancel`, asked before each block).
    case cancelled
}

/// The KDBX 4 HMAC block stream (docs/specs/README.md §1.2, https://keepass.info/help/kb/kdbx.html "HMAC block
/// stream"): block i = `HMAC-SHA-256(K_i, UInt64 LE i ‖ Int32 LE s ‖ M) ‖ Int32 LE s ‖ M`, the index i implicit;
/// the stream ends with an empty block (s = 0) that carries its own HMAC.
enum HMACBlockStream {
    /// Bytes of the HMAC and of the size field that precede each block's data.
    static let hmacLength = 32
    static let framingLength = 36
    /// The block size KeePass writes (kdbx.html: 1 MiB); a reader accepts any size.
    static let defaultBlockSize = 1 << 20

    /// The concatenated data of every block, each block authenticated in constant time before its bytes are kept.
    ///
    /// Hostile input: a size is checked against the bytes that remain before anything is read, and each block is
    /// hashed where it lies and copied once, into the output; the output never exceeds the input's size.
    /// `shouldCancel` is asked before each block.
    static func decode<Bytes: RandomAccessCollection<UInt8>>(
        _ bytes: Bytes, keys: KDBX4Keys, shouldCancel: () -> Bool = { false }
    ) throws(HMACBlockStreamError) -> [UInt8] where Bytes.Index == Int {
        var reader = ByteReader(bytes)
        var output = [UInt8]()
        var index: UInt64 = 0
        while true {
            if shouldCancel() { throw .cancelled }
            guard reader.remaining > 0 else { throw .missingFinalBlock(blockIndex: index) }
            guard let storedMAC = reader.readBytes(hmacLength), let size = reader.read(Int32.self) else {
                throw .truncated(blockIndex: index)
            }
            guard size >= 0 else { throw .negativeBlockSize(blockIndex: index) }
            guard let range = reader.readRange(Int(size)) else { throw .truncated(blockIndex: index) }
            let data = bytes[range]
            guard PlatformCrypto.constantTimeEqual(keys.blockHMAC(index: index, data: data), storedMAC) else {
                throw .authenticationFailed(blockIndex: index)
            }
            if data.isEmpty { break }
            output.append(contentsOf: data)
            // Cannot overflow: every block takes at least 36 input bytes.
            index += 1
        }
        guard reader.remaining == 0 else { throw .trailingBytes }
        return output
    }

    /// The stream for `data`: blocks of `blockSize` bytes (the last one shorter), then the empty final block.
    /// Used by the tests and by the writer (LOT-013).
    static func encode(_ data: [UInt8], keys: KDBX4Keys, blockSize: Int = defaultBlockSize) -> [UInt8] {
        let size = max(1, min(blockSize, Int(Int32.max)))
        var output = [UInt8]()
        output.reserveCapacity(data.count + framingLength * (data.count / size + 2))
        var index: UInt64 = 0
        var start = 0
        while true {
            let block = data[start..<min(start + size, data.count)]
            output += keys.blockHMAC(index: index, data: block)
            output.appendLittleEndian(Int32(block.count))
            output += block
            start += block.count
            index += 1
            // An empty block ends the stream: written once, after the data (or alone for empty data).
            if block.isEmpty { break }
        }
        return output
    }
}
