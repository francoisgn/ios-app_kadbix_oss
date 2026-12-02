// SPDX-License-Identifier: MPL-2.0
import CZlib

/// Why a GZip payload is refused.
public enum GZipError: Error, Equatable, Sendable {
    /// Not GZip, or damaged: bad header, bad DEFLATE data, CRC-32 or length mismatch (RFC 1952 §2.3).
    case corrupted
    /// The input ends before the end of a member.
    case truncated
    /// Decompression would produce more than the ceiling (the value), so it stopped: compression bomb protection.
    case outputAboveCeiling(Int)
    /// zlib failed for a reason the input does not explain (out of memory, version mismatch).
    case backendFailure
    /// The caller asked to stop (`shouldCancel`, asked before each output chunk).
    case cancelled
}

/// GZip (RFC 1952) through the system zlib, for KDBX compression flag 1 (docs/specs/README.md §1.2, header field 3).
///
/// zlib's `windowBits` 15 + 16 selects the GZip wrapper (zlib.h, `inflateInit2`/`deflateInit2`): zlib checks the
/// header, the CRC-32 and the length itself. Several members in a row decompress as one stream (RFC 1952 §2.2).
enum GZip {
    /// Largest DEFLATE window, plus 16 for the GZip wrapper (zlib.h).
    private static let gzipWindowBits: Int32 = 15 + 16
    /// Output produced per zlib call; the ceiling is checked before each chunk is kept.
    private static let chunkSize = 1 << 16

    /// The decompressed bytes, never more than `maximumOutputBytes`: the ceiling is checked before each chunk is
    /// appended, and the output buffer never reserves more than the ceiling. Peak memory is therefore the input, one
    /// 64 KiB chunk and the output buffer, which is at most the ceiling, plus, while it grows, the previous buffer
    /// (at most the ceiling too): under 2 × ceiling + 64 KiB besides the input. Buffers that held plaintext are
    /// zeroed. `shouldCancel` is asked before each chunk.
    static func decompress(
        _ input: [UInt8], maximumOutputBytes: Int, shouldCancel: () -> Bool = { false }
    ) throws(GZipError) -> [UInt8] {
        // Empty input needs no special case: zlib reports Z_BUF_ERROR with nothing left to give, so `.truncated`.
        var stream = z_stream()
        guard inflateInit2_(&stream, gzipWindowBits, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
            throw .backendFailure
        }
        defer { inflateEnd(&stream) }
        var output = [UInt8]()
        var chunk = [UInt8](repeating: 0, count: chunkSize)
        defer { PlatformCrypto.zeroize(&chunk) }
        var feeder = Feeder(count: input.count)
        let result: Result<Void, GZipError> = input.withUnsafeBufferPointer { inputBuffer in
            while true {
                if shouldCancel() { return .failure(.cancelled) }
                feeder.refill(&stream, from: inputBuffer)
                let status = chunk.withUnsafeMutableBufferPointer { outputBuffer in
                    stream.next_out = outputBuffer.baseAddress
                    stream.avail_out = uInt(outputBuffer.count)
                    return inflate(&stream, Z_NO_FLUSH)
                }
                let produced = chunk[0..<(chunkSize - Int(stream.avail_out))]
                // The ceiling is checked before the chunk is kept, so the output never exceeds it.
                guard produced.count <= maximumOutputBytes - output.count else {
                    return .failure(.outputAboveCeiling(maximumOutputBytes))
                }
                append(produced, to: &output, limit: maximumOutputBytes)
                switch status {
                case Z_OK:
                    continue
                case Z_STREAM_END:
                    if feeder.isExhausted(stream) { return .success(()) }
                    // RFC 1952 §2.2: another member follows.
                    guard inflateReset(&stream) == Z_OK else { return .failure(.backendFailure) }
                default:
                    return .failure(inflateError(status, inputExhausted: feeder.isExhausted(stream)))
                }
            }
        }
        if case .failure(let error) = result {
            PlatformCrypto.zeroize(&output)
            throw error
        }
        return output
    }

    /// The error for an `inflate` status other than `Z_OK` and `Z_STREAM_END` (zlib.h).
    private static func inflateError(_ status: Int32, inputExhausted: Bool) -> GZipError {
        switch status {
        // No progress possible: when every input byte was given, the member is not finished.
        case Z_BUF_ERROR: inputExhausted ? .truncated : .corrupted
        case Z_DATA_ERROR, Z_NEED_DICT, Z_STREAM_ERROR: .corrupted
        default: .backendFailure
        }
    }

    /// A single GZip member of `input` (default compression level). Used by the tests and by the writer (LOT-013).
    static func compress(_ input: [UInt8]) throws(GZipError) -> [UInt8] {
        var stream = z_stream()
        let initialised = deflateInit2_(
            &stream, Z_DEFAULT_COMPRESSION, Z_DEFLATED, gzipWindowBits, 8, Z_DEFAULT_STRATEGY, ZLIB_VERSION,
            Int32(MemoryLayout<z_stream>.size))
        guard initialised == Z_OK else { throw .backendFailure }
        defer { deflateEnd(&stream) }
        var output = [UInt8]()
        var chunk = [UInt8](repeating: 0, count: chunkSize)
        defer { PlatformCrypto.zeroize(&chunk) }
        var feeder = Feeder(count: input.count)
        let result: Result<Void, GZipError> = input.withUnsafeBufferPointer { inputBuffer in
            while true {
                feeder.refill(&stream, from: inputBuffer)
                let flush = feeder.isExhausted(stream) ? Z_FINISH : Z_NO_FLUSH
                let status = chunk.withUnsafeMutableBufferPointer { outputBuffer in
                    stream.next_out = outputBuffer.baseAddress
                    stream.avail_out = uInt(outputBuffer.count)
                    return deflate(&stream, flush)
                }
                append(chunk[0..<(chunkSize - Int(stream.avail_out))], to: &output, limit: .max)
                switch status {
                case Z_STREAM_END: return .success(())
                case Z_OK, Z_BUF_ERROR: continue
                default: return .failure(.backendFailure)
                }
            }
        }
        if case .failure(let error) = result { throw error }
        return output
    }

    /// Appends, growing the buffer by doubling (capped at `limit`, which the caller has checked the result fits) and
    /// zeroing the old storage, so no stale plaintext copy is freed unwiped (best effort, AGENTS.md §3.8).
    private static func append(_ bytes: ArraySlice<UInt8>, to output: inout [UInt8], limit: Int) {
        if output.count + bytes.count > output.capacity {
            var larger = [UInt8]()
            let needed = output.count + bytes.count
            let doubled = output.capacity > limit / 2 ? limit : max(2 * output.capacity, chunkSize)
            larger.reserveCapacity(max(needed, min(doubled, limit)))
            larger += output
            PlatformCrypto.zeroize(&output)
            output = larger
        }
        output += bytes
    }

    /// Hands the input to zlib in pieces of at most `UInt32.max` bytes, zlib's `avail_in` being a 32-bit count.
    private struct Feeder {
        let count: Int
        private(set) var given = 0

        init(count: Int) {
            self.count = count
        }

        mutating func refill(_ stream: inout z_stream, from buffer: UnsafeBufferPointer<UInt8>) {
            guard stream.avail_in == 0, given < count, let base = buffer.baseAddress else { return }
            let piece = min(count - given, Int(UInt32.max))
            stream.next_in = UnsafeMutablePointer(mutating: base + given)
            stream.avail_in = uInt(piece)
            given += piece
        }

        func isExhausted(_ stream: z_stream) -> Bool {
            stream.avail_in == 0 && given == count
        }
    }
}
