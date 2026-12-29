// SPDX-License-Identifier: MPL-2.0
// Short names on purpose: they are the paper's own (q, t0…t3, RS, a, b, R_r,i, T0, T1, F0, F1); a block is four
// 32-bit words, kept as a tuple so the block function allocates nothing.
// swiftlint:disable identifier_name large_tuple

/// Twofish with a 256-bit key, and its CBC mode with PKCS#7 padding, for reading KDBX files that use it.
///
/// Source: B. Schneier, J. Kelsey, D. Whiting, D. Wagner, C. Hall, N. Ferguson, "Twofish: A 128-Bit Block Cipher",
/// 15 June 1998 (https://www.schneier.com/wp-content/uploads/2016/02/paper-twofish-paper.pdf), §4; section numbers
/// below are the paper's. CBC is NIST SP 800-38A §6.2, PKCS#7 is RFC 5652 §6.3 (the shared `PKCS7` helper).
///
/// Twofish is not a built-in KeePass cipher (a plugin) but KeePassXC writes it: Kadbix reads it and never offers it
/// when creating a database (docs/specs/KDBX-NOTES.md G14). Only 256-bit keys: KDBX derives a 32-byte cipher key.
///
/// Side channels: the key-dependent S-boxes are precomputed tables indexed by secret data ("full keying", §5), so
/// the cache footprint depends on the key and the data. Swift gives no constant-time guarantee for table lookups,
/// and a bitsliced Twofish would be far slower. The exposure is accepted because Kadbix uses Twofish only to decrypt
/// a file on the user's own device, offline, after its HMAC has been checked, never as a network-facing oracle.
final class Twofish: @unchecked Sendable {
    // Unchecked Sendable: `keyMaterial` is written by `init` and by `wipe()`, which only `deinit` (and tests) call,
    // when no other reference can read it (the same pattern as `SecretBytes`).

    /// 256-bit keys only (§4.3 defines N = 128, 192, 256; KDBX uses SHA-256 output as the key).
    static let keyLength = 32
    /// 128-bit blocks (§4).
    static let blockLength = 16

    /// K0…K39 (§4.3.4) followed by the four 256-entry tables of g (§4.2): entry `x` of table `j` is the MDS column
    /// `j` times `s_j(x)`, so that g(X) is the xor of four lookups. All of it is key material.
    private var keyMaterial: [UInt32]
    private static let subkeyCount = 40
    private static let tableOffset = 40

    /// Expands a 32-byte key (§4.3). Refuses any other length.
    init(key: [UInt8]) throws(CryptoError) {
        var schedule = try KeySchedule(key: key)
        // L = S = (S3, S2, S1, S0) for k = 4 (§4.3, "S lists the words in reverse order"; §4.3.3 g(X) = h(X, S)).
        var list = [schedule.sboxKey[3], schedule.sboxKey[2], schedule.sboxKey[1], schedule.sboxKey[0]]
        defer { PlatformCrypto.zeroizeUnshared(&list) }
        keyMaterial = [UInt32](secretCount: Self.tableOffset + 4 * 256) { material in
            material += schedule.subkeys
            for position in 0..<4 {
                for input in 0...255 {
                    let output = Self.hByte(UInt8(input), position: position, list: list)
                    material.append(Self.mdsColumn[position][Int(output)])
                }
            }
        }
        PlatformCrypto.zeroizeUnshared(&schedule.subkeys)
        PlatformCrypto.zeroizeUnshared(&schedule.sboxKey)
    }

    deinit {
        wipe()
    }

    /// Overwrites the subkeys and the key-dependent tables with zeros. Only `deinit` calls it; internal for the tests.
    func wipe() {
        PlatformCrypto.zeroizeUnshared(&keyMaterial)
    }

    /// A copy of the key material, for the zeroisation test only: internal (reached through `@testable import`),
    /// never public. Not `#if DEBUG`: the release benchmark build (`swift test -c release`) compiles that test too.
    var keyMaterialWords: [UInt32] { keyMaterial }

    // MARK: Modes

    /// CBC decryption (SP 800-38A §6.2: P1 = D(C1) ⊕ IV, Pj = D(Cj) ⊕ Cj-1); with PKCS#7 the padding is checked and
    /// removed. This is what a KDBX reader calls for Twofish (G14).
    func cbcDecrypt(_ ciphertext: [UInt8], iv: [UInt8], padding: CBCPadding = .pkcs7) throws(CryptoError) -> [UInt8] {
        guard try PKCS7.checkCBCDecryptionInput(ciphertext, iv: iv, padding: padding) else { return [] }
        var data = ciphertext
        process(&data, chainingFrom: iv, encrypt: false)
        if padding == .pkcs7 { try PKCS7.removePadding(&data) }
        return data
    }

    /// CBC encryption (SP 800-38A §6.2), PKCS#7-padded by default. Kadbix never writes Twofish (G14): this serves the
    /// tests and the fixture tooling only.
    func cbcEncrypt(_ plaintext: [UInt8], iv: [UInt8], padding: CBCPadding = .pkcs7) throws(CryptoError) -> [UInt8] {
        guard iv.count == Self.blockLength else { throw .invalidIVLength }
        var data = padding == .pkcs7 ? PKCS7.padded(plaintext) : plaintext
        guard data.count.isMultiple(of: Self.blockLength) else { throw .invalidDataLength }
        process(&data, chainingFrom: iv, encrypt: true)
        return data
    }

    /// Encrypts every 16-byte block of `data` independently (ECB, the known-answer tests). `data` is left untouched
    /// when it is not whole blocks.
    func encryptBlocks(_ data: inout [UInt8]) throws(CryptoError) {
        guard data.count.isMultiple(of: Self.blockLength) else { throw .invalidDataLength }
        process(&data, chainingFrom: nil, encrypt: true)
    }

    /// Decrypts every 16-byte block of `data` independently (ECB, the known-answer tests).
    func decryptBlocks(_ data: inout [UInt8]) throws(CryptoError) {
        guard data.count.isMultiple(of: Self.blockLength) else { throw .invalidDataLength }
        process(&data, chainingFrom: nil, encrypt: false)
    }

    /// Runs the block function over whole blocks in place, chained as CBC when an IV is given.
    private func process(_ data: inout [UInt8], chainingFrom iv: [UInt8]?, encrypt: Bool) {
        // Byte order (§4): plaintext and ciphertext words are little-endian, P_i = Σ p_(4i+j) · 2^(8j).
        var chain = (UInt32(0), UInt32(0), UInt32(0), UInt32(0))
        if let iv {
            let words = [UInt32](littleEndianWordsOf: iv, count: 4)
            chain = (words[0], words[1], words[2], words[3])
        }
        let chained = iv != nil
        keyMaterial.withUnsafeBufferPointer { key in
            guard let key = key.baseAddress else { return }
            data.withUnsafeMutableBytes { bytes in
                for offset in stride(from: 0, to: bytes.count, by: Self.blockLength) {
                    let input = (
                        bytes.loadUnaligned(fromByteOffset: offset, as: UInt32.self).littleEndian,
                        bytes.loadUnaligned(fromByteOffset: offset + 4, as: UInt32.self).littleEndian,
                        bytes.loadUnaligned(fromByteOffset: offset + 8, as: UInt32.self).littleEndian,
                        bytes.loadUnaligned(fromByteOffset: offset + 12, as: UInt32.self).littleEndian
                    )
                    var output: (UInt32, UInt32, UInt32, UInt32)
                    if encrypt {
                        output = Self.encrypt(
                            (input.0 ^ chain.0, input.1 ^ chain.1, input.2 ^ chain.2, input.3 ^ chain.3), key)
                        if chained { chain = output }
                    } else {
                        output = Self.decrypt(input, key)
                        output = (output.0 ^ chain.0, output.1 ^ chain.1, output.2 ^ chain.2, output.3 ^ chain.3)
                        if chained { chain = input }
                    }
                    bytes.storeBytes(of: output.0.littleEndian, toByteOffset: offset, as: UInt32.self)
                    bytes.storeBytes(of: output.1.littleEndian, toByteOffset: offset + 4, as: UInt32.self)
                    bytes.storeBytes(of: output.2.littleEndian, toByteOffset: offset + 8, as: UInt32.self)
                    bytes.storeBytes(of: output.3.littleEndian, toByteOffset: offset + 12, as: UInt32.self)
                }
            }
        }
    }

    // MARK: Block function (§4.1)

    /// g (§4.2) with the full-keying tables: the four S-box outputs already multiplied by their MDS column.
    @inline(__always)
    private static func g(_ x: UInt32, _ key: UnsafePointer<UInt32>) -> UInt32 {
        let tables = key + tableOffset
        return tables[Int(x & 0xFF)] ^ tables[256 + Int((x >> 8) & 0xFF)]
            ^ tables[512 + Int((x >> 16) & 0xFF)] ^ tables[768 + Int(x >> 24)]
    }

    /// §4.1: input whitening, 16 rounds of F (with the PHT and the 1-bit rotations), output whitening that undoes
    /// the last swap: C_i = R_16,(i+2) mod 4 ⊕ K_(i+4).
    @inline(__always)
    private static func encrypt(
        _ p: (UInt32, UInt32, UInt32, UInt32), _ k: UnsafePointer<UInt32>
    ) -> (UInt32, UInt32, UInt32, UInt32) {
        var r0 = p.0 ^ k[0], r1 = p.1 ^ k[1], r2 = p.2 ^ k[2], r3 = p.3 ^ k[3]
        for round in 0..<16 {
            let t0 = g(r0, k), t1 = g(r1.rotatedLeft(by: 8), k)
            let f0 = t0 &+ t1 &+ k[2 * round + 8]
            let f1 = t0 &+ (t1 &<< 1) &+ k[2 * round + 9]
            // R_r+1,0 = ROR(R_r,2 ⊕ F0, 1); R_r+1,1 = ROL(R_r,3, 1) ⊕ F1; then the halves swap.
            let next0 = (r2 ^ f0).rotatedLeft(by: 31)
            let next1 = r3.rotatedLeft(by: 1) ^ f1
            r2 = r0
            r3 = r1
            r0 = next0
            r1 = next1
        }
        return (r2 ^ k[4], r3 ^ k[5], r0 ^ k[6], r1 ^ k[7])
    }

    /// The inverse of `encrypt`, round by round from R_16 down to R_0 (the equations of §4.1 solved for R_r).
    @inline(__always)
    private static func decrypt(
        _ c: (UInt32, UInt32, UInt32, UInt32), _ k: UnsafePointer<UInt32>
    ) -> (UInt32, UInt32, UInt32, UInt32) {
        var r2 = c.0 ^ k[4], r3 = c.1 ^ k[5], r0 = c.2 ^ k[6], r1 = c.3 ^ k[7]
        for round in (0..<16).reversed() {
            // R_r,0 = R_r+1,2 and R_r,1 = R_r+1,3 feed F; then R_r,2 = ROL(R_r+1,0, 1) ⊕ F0, R_r,3 = ROR(R_r+1,1 ⊕ F1, 1).
            let t0 = g(r2, k), t1 = g(r3.rotatedLeft(by: 8), k)
            let f0 = t0 &+ t1 &+ k[2 * round + 8]
            let f1 = t0 &+ (t1 &<< 1) &+ k[2 * round + 9]
            let previous2 = r0.rotatedLeft(by: 1) ^ f0
            let previous3 = (r1 ^ f1).rotatedLeft(by: 31)
            r0 = r2
            r1 = r3
            r2 = previous2
            r3 = previous3
        }
        return (r0 ^ k[0], r1 ^ k[1], r2 ^ k[2], r3 ^ k[3])
    }
}

// MARK: - Key schedule (§4.3)

extension Twofish {
    /// The two products of the key schedule the paper names: the S-box key words S0…S3 (RS code, §4.3) and the
    /// expanded key words K0…K39 (§4.3.4). Key material: `Twofish.init` zeroes its copy once the tables are built.
    struct KeySchedule {
        /// S_i = RS · (m_8i … m_8i+7), i = 0…3, in that order (ECB_IVAL.TXT prints them in the same order).
        var sboxKey: [UInt32]
        /// K_0 … K_39.
        var subkeys: [UInt32]

        init(key: [UInt8]) throws(CryptoError) {
            guard key.count == Twofish.keyLength else { throw .invalidKeyLength }
            // §4.3: M_i = Σ m_(4i+j) · 2^(8j); Me = (M0, M2, M4, M6), Mo = (M1, M3, M5, M7).
            var words = [UInt32](littleEndianWordsOf: key, count: 8)
            var even = [words[0], words[2], words[4], words[6]]
            var odd = [words[1], words[3], words[5], words[7]]
            defer {
                PlatformCrypto.zeroizeUnshared(&words)
                PlatformCrypto.zeroizeUnshared(&even)
                PlatformCrypto.zeroizeUnshared(&odd)
            }
            sboxKey = (0..<4).map { index in
                let group = key[(8 * index)..<(8 * index + 8)]
                var word: UInt32 = 0
                for (row, coefficients) in Twofish.rs.enumerated() {
                    var byte: UInt8 = 0
                    for (coefficient, keyByte) in zip(coefficients, group) {
                        byte ^= Twofish.multiply(coefficient, keyByte, modulus: Twofish.rsModulus)
                    }
                    word |= UInt32(byte) << (8 * row)
                }
                return word
            }
            // §4.3.4: ρ = 2^24 + 2^16 + 2^8 + 2^0; A_i = h(2iρ, Me), B_i = ROL(h((2i+1)ρ, Mo), 8);
            // K_2i = A_i + B_i, K_2i+1 = ROL(A_i + 2 B_i, 9), all mod 2^32.
            let rho: UInt32 = 0x0101_0101
            subkeys = [UInt32](secretCount: Twofish.subkeyCount) { subkeys in
                for index in 0..<UInt32(Twofish.subkeyCount / 2) {
                    let a = Twofish.h(2 * index * rho, list: even)
                    let b = Twofish.h((2 * index + 1) * rho, list: odd).rotatedLeft(by: 8)
                    subkeys.append(a &+ b)
                    subkeys.append((a &+ (b &<< 1)).rotatedLeft(by: 9))
                }
            }
        }
    }

    /// h (§4.3.2) for k = 4: each byte through its chain of q permutations and key bytes, then the MDS matrix.
    static func h(_ x: UInt32, list: [UInt32]) -> UInt32 {
        var result: UInt32 = 0
        for position in 0..<4 {
            let output = hByte(UInt8(truncatingIfNeeded: x >> (8 * position)), position: position, list: list)
            result ^= mdsColumn[position][Int(output)]
        }
        return result
    }

    /// Byte `position` of h before the MDS step (§4.3.2, k = 4): y_3,j = q[y_4,j] ⊕ l_3,j, y_2,j = q[y_3,j] ⊕ l_2,j,
    /// y_j = q[q[q[y_2,j] ⊕ l_1,j] ⊕ l_0,j], with the q of each step given by `qChains` (Figure 2).
    static func hByte(_ input: UInt8, position: Int, list: [UInt32]) -> UInt8 {
        let chain = qChains[position]
        var value = input
        for stage in 0..<4 {
            // Stage 0 xors l_3,j (the last list word), stage 3 xors l_0,j: l_i,j = L_i / 2^(8j) mod 2^8.
            let keyByte = UInt8(truncatingIfNeeded: list[3 - stage] >> (8 * position))
            value = q[chain[stage]][Int(value)] ^ keyByte
        }
        return q[chain[4]][Int(value)]
    }

    /// The q permutation applied at each of the five steps of h, innermost first, for byte positions 0…3 (§4.3.2
    /// equations for k = 4, Figure 2): position 0 is q1, q1, q0, q0, q1.
    private static let qChains: [[Int]] = [
        [1, 1, 0, 0, 1],
        [0, 1, 1, 0, 0],
        [0, 0, 0, 1, 1],
        [1, 0, 1, 1, 0]
    ]

    // MARK: Fixed tables

    /// q0 and q1 (§4.3.5), built once from their four 4-bit S-boxes t0…t3.
    static let q: [[UInt8]] = [
        makeQ([
            [0x8, 0x1, 0x7, 0xD, 0x6, 0xF, 0x3, 0x2, 0x0, 0xB, 0x5, 0x9, 0xE, 0xC, 0xA, 0x4],
            [0xE, 0xC, 0xB, 0x8, 0x1, 0x2, 0x3, 0x5, 0xF, 0x4, 0xA, 0x6, 0x7, 0x0, 0x9, 0xD],
            [0xB, 0xA, 0x5, 0xE, 0x6, 0xD, 0x9, 0x0, 0xC, 0x8, 0xF, 0x3, 0x2, 0x4, 0x7, 0x1],
            [0xD, 0x7, 0xF, 0x4, 0x1, 0x2, 0x6, 0xE, 0x9, 0xB, 0x3, 0x0, 0x8, 0x5, 0xC, 0xA]
        ]),
        makeQ([
            [0x2, 0x8, 0xB, 0xD, 0xF, 0x7, 0x6, 0xE, 0x3, 0x1, 0x9, 0x4, 0x0, 0xA, 0xC, 0x5],
            [0x1, 0xE, 0x2, 0xB, 0x4, 0xC, 0x3, 0x7, 0x6, 0xD, 0xA, 0x5, 0xF, 0x9, 0x0, 0x8],
            [0x4, 0xC, 0x7, 0x5, 0x1, 0x6, 0x9, 0xA, 0x0, 0xE, 0xD, 0x8, 0x2, 0xB, 0x3, 0xF],
            [0xB, 0x9, 0x5, 0x1, 0xC, 0x3, 0xD, 0xE, 0x6, 0x4, 0x7, 0xF, 0x2, 0x0, 0x8, 0xA]
        ])
    ]

    /// §4.3.5: split into nibbles a0, b0; two rounds of mixing (a ⊕ b, a ⊕ ROR4(b, 1) ⊕ 8a mod 16) and 4-bit
    /// S-boxes; y = 16 b4 + a4.
    private static func makeQ(_ t: [[UInt8]]) -> [UInt8] {
        func ror4(_ nibble: UInt8) -> UInt8 { ((nibble >> 1) | (nibble << 3)) & 0xF }
        return (0...255).map { (x: Int) -> UInt8 in
            var a = UInt8(x >> 4), b = UInt8(x & 0xF)
            for round in 0..<2 {
                let mixedA = a ^ b
                let mixedB = (a ^ ror4(b) ^ (a << 3)) & 0xF
                a = t[2 * round][Int(mixedA)]
                b = t[2 * round + 1][Int(mixedB)]
            }
            return b << 4 | a
        }
    }

    /// GF(2^8) for the MDS matrix: v(x) = x^8 + x^6 + x^5 + x^3 + 1 (§4.2).
    static let mdsModulus: UInt16 = 0x169
    /// GF(2^8) for the RS matrix: w(x) = x^8 + x^6 + x^3 + x^2 + 1 (§4.3).
    static let rsModulus: UInt16 = 0x14D

    /// The MDS matrix (§4.2), rows top to bottom.
    static let mds: [[UInt8]] = [
        [0x01, 0xEF, 0x5B, 0x5B],
        [0x5B, 0xEF, 0xEF, 0x01],
        [0xEF, 0x5B, 0x01, 0xEF],
        [0xEF, 0x01, 0xEF, 0x5B]
    ]

    /// The RS matrix (§4.3), rows top to bottom.
    static let rs: [[UInt8]] = [
        [0x01, 0xA4, 0x55, 0x87, 0x5A, 0x58, 0xDB, 0x9E],
        [0xA4, 0x56, 0x82, 0xF3, 0x1E, 0xC6, 0x68, 0xE5],
        [0x02, 0xA1, 0xFC, 0xC1, 0x47, 0xAE, 0x3D, 0x19],
        [0xA4, 0x55, 0x87, 0x5A, 0x58, 0xDB, 0x9E, 0x03]
    ]

    /// `mdsColumn[j][y]` = column j of the MDS matrix times y, as the word Z = Σ z_i · 2^(8i) (§4.2).
    static let mdsColumn: [[UInt32]] = (0..<4).map { column in
        (0...255).map { (value: Int) -> UInt32 in
            var word: UInt32 = 0
            for row in 0..<4 {
                word |= UInt32(multiply(mds[row][column], UInt8(value), modulus: mdsModulus)) << (8 * row)
            }
            return word
        }
    }

    /// Product in GF(2)[x]/modulus, bytes read as polynomials with bit i the coefficient of x^i (§4.2).
    static func multiply(_ lhs: UInt8, _ rhs: UInt8, modulus: UInt16) -> UInt8 {
        var product: UInt16 = 0
        var multiplicand = UInt16(lhs)
        var multiplier = rhs
        while multiplier != 0 {
            if multiplier & 1 != 0 { product ^= multiplicand }
            multiplicand <<= 1
            if multiplicand & 0x100 != 0 { multiplicand ^= modulus }
            multiplier >>= 1
        }
        return UInt8(product)
    }
}
// swiftlint:enable identifier_name large_tuple
