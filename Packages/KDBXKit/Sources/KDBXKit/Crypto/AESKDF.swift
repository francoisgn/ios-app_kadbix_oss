// SPDX-License-Identifier: MPL-2.0

extension CryptoBackend {
    /// AES-KDF, KDF UUID C9D9F39A-628A-4460-BF74-0D08C18A4FEA (docs/specs/README.md §1.2).
    ///
    /// The official page gives only the parameters (`S` seed, `R` rounds); the transform is gap G2 of
    /// docs/specs/KDBX-NOTES.md, implemented from the prose fact in docs/specs/derived/KEEFORGE-132966f.md §G2:
    /// the 32-byte composite key is encrypted as two independent 16-byte blocks with AES-256 (key = seed) in ECB
    /// mode, `rounds` times, then hashed with SHA-256. No bound on `rounds` here: see the LOT-008 note below.
    static func aesKDF(key: [UInt8], seed: [UInt8], rounds: UInt64) throws(CryptoError) -> [UInt8] {
        // LOT-008: the KDF-parameter reader bounds `rounds` before calling this (a hostile file must not hang unlock).
        guard key.count == 32 else { throw .invalidDataLength }
        var transformed = key
        defer { zeroize(&transformed) }
        try aes256ECBEncrypt(&transformed, key: seed, rounds: rounds)
        return sha256(transformed)
    }
}
