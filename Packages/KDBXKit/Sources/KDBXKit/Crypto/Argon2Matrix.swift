// SPDX-License-Identifier: MPL-2.0
import Foundation

// MARK: - Memory matrix

extension Argon2 {
    /// The memory matrix B[i][j] and the fill schedule (RFC 9106 §3.2 steps 2–7, §3.4).
    ///
    /// `@unchecked Sendable`: lanes of one slice write disjoint segments and read only blocks finished before the
    /// slice began (RFC 9106 §3.4), and `concurrentPerform` returns only when every lane is done.
    struct Matrix: @unchecked Sendable {
        let words: UnsafeMutablePointer<UInt64>
        let blockCount: Int
        let lanes: Int
        let laneLength: Int
        let segmentLength: Int
        let passes: Int
        let version: Argon2Version
        let type: Argon2Type

        init(blockCount: Int, lanes: Int, passes: Int, version: Argon2Version, type: Argon2Type) {
            self.blockCount = blockCount
            self.lanes = lanes
            laneLength = blockCount / lanes
            segmentLength = laneLength / Argon2.syncPoints
            self.passes = passes
            self.version = version
            self.type = type
            // 64-byte alignment keeps every block on cache-line boundaries.
            words = UnsafeMutableRawPointer
                .allocate(byteCount: blockCount * Argon2.blockBytes, alignment: 64)
                .bindMemory(to: UInt64.self, capacity: blockCount * Argon2.blockWords)
        }

        /// Steps 3 and 4: B[i][0] = H'^1024(H_0 || LE32(0) || LE32(i)), B[i][1] likewise with LE32(1).
        func fillFirstBlocks(seed: [UInt8]) {
            for lane in 0..<lanes {
                for column in 0..<2 {
                    var input = [UInt8](secretCount: seed.count + 8) { input in
                        input += seed
                        input.appendLittleEndian(UInt32(column))
                        input.appendLittleEndian(UInt32(lane))
                    }
                    var block = Argon2.variableLengthHash(input, length: Argon2.blockBytes)
                    let target = words + (lane * laneLength + column) * Argon2.blockWords
                    // Read in place: a reader would share the storage, and the wipe below would then zero a copy.
                    block.withUnsafeBytes { bytes in
                        for word in 0..<Argon2.blockWords {
                            target[word] = UInt64(littleEndian: bytes.loadUnaligned(fromByteOffset: 8 * word, as: UInt64.self))
                        }
                    }
                    PlatformCrypto.zeroizeUnshared(&input)
                    PlatformCrypto.zeroizeUnshared(&block)
                }
            }
        }

        /// Steps 5 and 6: every pass, slice by slice; the lanes of a slice run in parallel. `shouldCancel` is asked
        /// before each slice, between the synchronisation points, so no lane is left running when it throws.
        func fillMemory(shouldCancel: () -> Bool) throws(Argon2Error) {
            for pass in 0..<passes {
                for slice in 0..<Argon2.syncPoints {
                    guard !shouldCancel() else { throw .cancelled }
                    if lanes == 1 {
                        fillSegment(pass: pass, slice: slice, lane: 0)
                    } else {
                        DispatchQueue.concurrentPerform(iterations: lanes) { lane in
                            fillSegment(pass: pass, slice: slice, lane: lane)
                        }
                    }
                }
            }
        }

        /// Steps 7 and 8: C = XOR of the last column, tag = H'^T(C).
        func finalTag(length: Int) -> [UInt8] {
            var last = [UInt64](repeating: 0, count: Argon2.blockWords)
            for lane in 0..<lanes {
                let block = words + (lane * laneLength + laneLength - 1) * Argon2.blockWords
                for word in 0..<Argon2.blockWords {
                    last[word] ^= block[word]
                }
            }
            var bytes = [UInt8](secretCount: Argon2.blockBytes) { bytes in
                for word in last { bytes.appendLittleEndian(word) }
            }
            defer {
                PlatformCrypto.zeroizeUnshared(&last)
                PlatformCrypto.zeroizeUnshared(&bytes)
            }
            return Argon2.variableLengthHash(bytes, length: length)
        }

        /// Zeroes the whole matrix, then frees it (AGENTS.md §3.8). Best effort: the stores go through an opaque
        /// call so the optimiser cannot drop them as dead before the release.
        func wipeAndRelease() {
            secureZero(UnsafeMutableRawPointer(words), byteCount: blockCount * Argon2.blockBytes)
            words.deallocate()
        }

        /// Fills one segment: lane `lane`, slice `slice` of pass `pass` (RFC 9106 §3.4).
        private func fillSegment(pass: Int, slice: Int, lane: Int) {
            // Scratch on the stack: two blocks for G, plus input, address and zero blocks for the
            // data-independent addressing. No allocation inside the block loop.
            withUnsafeTemporaryAllocation(of: UInt64.self, capacity: 5 * Argon2.blockWords) { scratch in
                guard let base = scratch.baseAddress else { return }
                base.initialize(repeating: 0, count: scratch.count)
                defer { secureZero(UnsafeMutableRawPointer(base), byteCount: scratch.count * 8) }
                let work = Compression(
                    xorBlock: base, permuted: base + Argon2.blockWords)
                let input = base + 2 * Argon2.blockWords
                let addresses = base + 3 * Argon2.blockWords
                let zero = UnsafePointer(base + 4 * Argon2.blockWords)

                // RFC 9106 §3.4.1.3: Argon2id is data-independent in slices 0 and 1 of pass 0.
                let independent = type == .argon2i || (type == .argon2id && pass == 0 && slice < 2)
                if independent {
                    // Z = LE64(r) || LE64(l) || LE64(sl) || LE64(m') || LE64(t) || LE64(y) (RFC 9106 §3.4.1.2).
                    input[0] = UInt64(pass)
                    input[1] = UInt64(lane)
                    input[2] = UInt64(slice)
                    input[3] = UInt64(blockCount)
                    input[4] = UInt64(passes)
                    input[5] = UInt64(type.rawValue)
                }

                // B[i][0] and B[i][1] are already set in the first slice of the first pass (steps 3 and 4).
                let startIndex = pass == 0 && slice == 0 ? 2 : 0
                // From v1.3 later passes XOR the new block into the old one; v1.0 overwrites it (Argon2
                // specification v1.3, Appendix C.1; RFC 9106 §3.2 step 6 describes v1.3 only; KDBX-NOTES G16).
                let xorIntoOld = version == .v13 && pass > 0
                let laneStart = lane * laneLength
                var column = slice * segmentLength + startIndex
                var previousColumn = column == 0 ? laneLength - 1 : column - 1

                for index in startIndex..<segmentLength {
                    let pseudoRandom: UInt64
                    if independent {
                        if index == startIndex || index % Argon2.blockWords == 0 {
                            // Address block number index/128 + 1: G(ZERO, G(ZERO, Z || LE64(counter) || ZERO(968))).
                            input[6] = UInt64(index / Argon2.blockWords + 1)
                            work.compress(zero, UnsafePointer(input), into: addresses, xorIntoOld: false)
                            work.compress(zero, UnsafePointer(addresses), into: addresses, xorIntoOld: false)
                        }
                        pseudoRandom = addresses[index % Argon2.blockWords]
                    } else {
                        // Argon2d: J_1 || J_2 are the first 64 bits of B[i][j-1] (RFC 9106 §3.4.1.1).
                        pseudoRandom = words[(laneStart + previousColumn) * Argon2.blockWords]
                    }

                    let reference = referenceBlock(
                        pseudoRandom: pseudoRandom, pass: pass, slice: slice, lane: lane, index: index)
                    work.compress(
                        UnsafePointer(words + (laneStart + previousColumn) * Argon2.blockWords),
                        UnsafePointer(words + reference * Argon2.blockWords),
                        into: words + (laneStart + column) * Argon2.blockWords,
                        xorIntoOld: xorIntoOld)
                    previousColumn = column
                    column += 1
                }
            }
        }

        /// Index, in blocks from the start of the matrix, of B[l][z] (RFC 9106 §3.4.2).
        @inline(__always)
        private func referenceBlock(pseudoRandom: UInt64, pass: Int, slice: Int, lane: Int, index: Int) -> Int {
            // l = J_2 mod p, except in the first slice of the first pass, which stays in its own lane.
            let referenceLane = pass == 0 && slice == 0 ? lane : Int((pseudoRandom >> 32) % UInt64(lanes))
            let sameLane = referenceLane == lane
            // |W|: the finished segments that may be referenced (all of them in pass 0, the last SL - 1 = 3
            // otherwise), plus, in the own lane, the blocks of the current segment before B[i][j-1]; another
            // lane loses its very last finished block when B[i][j] starts a segment.
            let finished = pass == 0 ? slice * segmentLength : laneLength - segmentLength
            let areaSize = sameLane ? finished + index - 1 : finished - (index == 0 ? 1 : 0)
            // J_1 -> |W| - 1 - (|W| · (J_1² / 2^32)) / 2^32 (RFC 9106 §3.4.2, Figure 13).
            let selector = pseudoRandom & 0xFFFF_FFFF // J_1
            let x = (selector &* selector) >> 32
            let y = (UInt64(areaSize) &* x) >> 32
            let relative = areaSize - 1 - Int(y)
            // W starts after the current slice from pass 1 on (oldest finished segment first).
            let start = pass == 0 || slice == Argon2.syncPoints - 1 ? 0 : (slice + 1) * segmentLength
            return referenceLane * laneLength + (start + relative) % laneLength
        }
    }
}

// MARK: - Compression function G (RFC 9106 §3.5, §3.6)

/// G with its two scratch blocks: R = X XOR Y, and Q/Z, the copy of R the permutation P works on.
private struct Compression {
    let xorBlock: UnsafeMutablePointer<UInt64>
    let permuted: UnsafeMutablePointer<UInt64>

    /// `out = G(x, y)`, or `out ^= G(x, y)` when `xorIntoOld` (RFC 9106 §3.2 step 6, version 0x13).
    @inline(__always)
    func compress(
        _ x: UnsafePointer<UInt64>, _ y: UnsafePointer<UInt64>, into out: UnsafeMutablePointer<UInt64>,
        xorIntoOld: Bool
    ) {
        for word in 0..<Argon2.blockWords {
            let value = x[word] ^ y[word]
            xorBlock[word] = value
            permuted[word] = value
        }
        // P on each row of eight 16-byte registers (words 16r...16r+15), then on each column: register c + 8k
        // is words 2c + 16k and 2c + 16k + 1 (RFC 9106 §3.5, Figure 15).
        for row in 0..<8 {
            permute(permuted + 16 * row, stride: 2)
        }
        for column in 0..<8 {
            permute(permuted + 2 * column, stride: 16)
        }
        if xorIntoOld {
            for word in 0..<Argon2.blockWords {
                out[word] ^= permuted[word] ^ xorBlock[word]
            }
        } else {
            for word in 0..<Argon2.blockWords {
                out[word] = permuted[word] ^ xorBlock[word]
            }
        }
    }
}

// The locals and arguments below keep the one- and two-letter names of RFC 9106 §3.6 (v_0...v_15, a, b, c, d).
// swiftlint:disable identifier_name

/// Permutation P (RFC 9106 §3.6) on eight 16-byte registers S_0...S_7, register k being the words at
/// `stride·k` (v_2k) and `stride·k + 1` (v_2k+1).
@inline(__always)
private func permute(_ registers: UnsafeMutablePointer<UInt64>, stride: Int) {
    var v0 = registers[0], v1 = registers[1]
    var v2 = registers[stride], v3 = registers[stride + 1]
    var v4 = registers[2 * stride], v5 = registers[2 * stride + 1]
    var v6 = registers[3 * stride], v7 = registers[3 * stride + 1]
    var v8 = registers[4 * stride], v9 = registers[4 * stride + 1]
    var v10 = registers[5 * stride], v11 = registers[5 * stride + 1]
    var v12 = registers[6 * stride], v13 = registers[6 * stride + 1]
    var v14 = registers[7 * stride], v15 = registers[7 * stride + 1]
    // RFC 9106 Figure 18: columns, then diagonals of the 4x4 matrix of words.
    mixBlaMka(&v0, &v4, &v8, &v12)
    mixBlaMka(&v1, &v5, &v9, &v13)
    mixBlaMka(&v2, &v6, &v10, &v14)
    mixBlaMka(&v3, &v7, &v11, &v15)
    mixBlaMka(&v0, &v5, &v10, &v15)
    mixBlaMka(&v1, &v6, &v11, &v12)
    mixBlaMka(&v2, &v7, &v8, &v13)
    mixBlaMka(&v3, &v4, &v9, &v14)
    registers[0] = v0
    registers[1] = v1
    registers[stride] = v2
    registers[stride + 1] = v3
    registers[2 * stride] = v4
    registers[2 * stride + 1] = v5
    registers[3 * stride] = v6
    registers[3 * stride + 1] = v7
    registers[4 * stride] = v8
    registers[4 * stride + 1] = v9
    registers[5 * stride] = v10
    registers[5 * stride + 1] = v11
    registers[6 * stride] = v12
    registers[6 * stride + 1] = v13
    registers[7 * stride] = v14
    registers[7 * stride + 1] = v15
}

/// GB (RFC 9106 §3.6, Figure 19): the BLAKE2b G with each addition a + b replaced by a + b + 2·trunc(a)·trunc(b).
@inline(__always)
private func mixBlaMka(_ a: inout UInt64, _ b: inout UInt64, _ c: inout UInt64, _ d: inout UInt64) {
    a = blaMka(a, b)
    d = rotateRight(d ^ a, by: 32)
    c = blaMka(c, d)
    b = rotateRight(b ^ c, by: 24)
    a = blaMka(a, b)
    d = rotateRight(d ^ a, by: 16)
    c = blaMka(c, d)
    b = rotateRight(b ^ c, by: 63)
}

/// (x + y + 2·trunc(x)·trunc(y)) mod 2^64, trunc keeping the 32 low bits (RFC 9106 §2, §3.6).
@inline(__always)
private func blaMka(_ x: UInt64, _ y: UInt64) -> UInt64 {
    x &+ y &+ 2 &* (x & 0xFFFF_FFFF) &* (y & 0xFFFF_FFFF)
}

// swiftlint:enable identifier_name
