// SPDX-License-Identifier: MPL-2.0

/// A synchronous stream cipher: `xor` combines data with the next keystream bytes and keeps its position, so one
/// instance encrypts or decrypts a sequence of messages as one continuous stream.
///
/// KDBX needs exactly this for the inner random stream: one instance, never reset, protected values in document order
/// (docs/specs/README.md §1.2 "Inner encryption"). It is a class because that state must be shared, not copied.
protocol KeystreamCipher: AnyObject {
    /// XORs `data` in place with the next `data.count` keystream bytes; consumes exactly that many bytes.
    /// Throws `CryptoError.keystreamExhausted`, changing nothing, when the block counter cannot cover the request.
    func xor(_ data: inout [UInt8]) throws(CryptoError)
}

/// The block function of a 64-byte-block cipher of the Salsa20 family (Salsa20 spec §9, RFC 8439 §2.3).
protocol KeystreamBlockFunction {
    /// The last valid block counter: 2^32 - 1 for ChaCha20 (RFC 8439 §2.3), 2^64 - 1 for Salsa20 (spec §10).
    static var maxCounter: UInt64 { get }

    /// Writes the 64-byte keystream block number `counter` into `block` (exactly 64 bytes).
    func block(counter: UInt64, into block: UnsafeMutableRawBufferPointer)

    /// Overwrites the key material (AGENTS.md §3.8).
    mutating func zeroize()
}

/// Keystream bytes per block (RFC 8439 §2.3, Salsa20 spec §8).
let keystreamBlockLength = 64

/// Streaming keystream over a block function: buffers the current block so that calls may start and end anywhere.
final class BlockKeystream<Core: KeystreamBlockFunction>: KeystreamCipher {
    private var core: Core
    /// The current block; its last `bufferedCount` bytes are not used yet.
    private var buffer = [UInt8](repeating: 0, count: keystreamBlockLength)
    private var bufferedCount = 0
    /// Counter of the next block to compute; meaningless once `exhausted`.
    private var nextCounter: UInt64
    /// True once the block for `Core.maxCounter` has been computed: no further block exists.
    private var exhausted = false

    init(core: Core, counter: UInt64) {
        self.core = core
        self.nextCounter = counter
    }

    deinit {
        // Best effort (AGENTS.md §3.8): key words and the unused keystream; copies made by the runtime are not reached.
        core.zeroize()
        PlatformCrypto.zeroize(&buffer)
    }

    func xor(_ data: inout [UInt8]) throws(CryptoError) {
        let fromBuffer = min(bufferedCount, data.count)
        let fresh = data.count - fromBuffer
        if fresh > 0 {
            // Check the whole request before touching anything, so a refused call consumes nothing.
            let blocksNeeded = UInt64((fresh + keystreamBlockLength - 1) / keystreamBlockLength)
            guard !exhausted, blocksNeeded - 1 <= Core.maxCounter - nextCounter else { throw .keystreamExhausted }
        }
        data.withUnsafeMutableBytes { output in
            buffer.withUnsafeMutableBytes { block in
                var position = 0
                var used = keystreamBlockLength - bufferedCount
                while position < output.count {
                    if used == keystreamBlockLength {
                        core.block(counter: nextCounter, into: block)
                        if nextCounter == Core.maxCounter { exhausted = true } else { nextCounter += 1 }
                        used = 0
                    }
                    let count = min(keystreamBlockLength - used, output.count - position)
                    for index in 0..<count {
                        output[position + index] ^= block[used + index]
                    }
                    position += count
                    used += count
                }
                bufferedCount = keystreamBlockLength - used
            }
        }
    }
}

extension UInt32 {
    /// Left rotation, `<<<` in RFC 8439 §2.1 and the Salsa20 spec §2.
    @inline(__always)
    func rotatedLeft(by count: UInt32) -> UInt32 {
        (self &<< count) | (self &>> (32 &- count))
    }
}

/// The 16 words of one block, as a tuple so that the block functions allocate nothing.
typealias KeystreamWords = ( // swiftlint:disable:this large_tuple
    UInt32, UInt32, UInt32, UInt32, UInt32, UInt32, UInt32, UInt32,
    UInt32, UInt32, UInt32, UInt32, UInt32, UInt32, UInt32, UInt32
)

extension UnsafeMutableRawBufferPointer {
    /// Stores 16 words little-endian (RFC 8439 §2.3 serialization, Salsa20 spec §8 `littleendian⁻¹`).
    @inline(__always)
    func storeLittleEndianWords(_ words: KeystreamWords) {
        Swift.withUnsafeBytes(of: words) { source in
            for index in 0..<16 {
                let word = source.load(fromByteOffset: 4 * index, as: UInt32.self)
                storeBytes(of: word.littleEndian, toByteOffset: 4 * index, as: UInt32.self)
            }
        }
    }
}

extension [UInt32] {
    /// `count` little-endian words read from `bytes` (RFC 8439 §2.3, Salsa20 spec §7); the caller checked the length.
    init(littleEndianWordsOf bytes: [UInt8], count: Int) {
        var reader = ByteReader(bytes)
        self = (0..<count).map { _ in reader.read(UInt32.self) ?? 0 }
    }
}
