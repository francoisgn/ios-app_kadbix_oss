// SPDX-License-Identifier: MPL-2.0

extension CryptoBackend {
    /// Rounds run between two cancellation checks: a few milliseconds of AES on any supported device.
    static var aesKDFRoundsPerCheck: UInt64 { 1 << 16 }

    /// AES-KDF, KDF UUID C9D9F39A-628A-4460-BF74-0D08C18A4FEA (docs/specs/README.md §1.2).
    ///
    /// The official page gives only the parameters (`S` seed, `R` rounds); the transform is gap G2 of
    /// docs/specs/KDBX-NOTES.md, implemented from the prose fact in docs/specs/derived/KEEFORGE-132966f.md §G2:
    /// the 32-byte composite key is encrypted as two independent 16-byte blocks with AES-256 (key = seed) in ECB
    /// mode, `rounds` times, then hashed with SHA-256.
    ///
    /// `rounds` is not bounded: the spec types `R` as UInt64 with no limit, and lesson K9 refuses only what cannot be
    /// legitimate. A costly file is the caller's to warn about, and `shouldCancel`, asked before every
    /// `aesKDFRoundsPerCheck` rounds, stops a hostile one. Each round's output is the next round's input, so running
    /// the rounds in chunks changes nothing.
    /// Throws `.cancelled` when asked to stop, the intermediate state wiped.
    static func aesKDF(
        key: [UInt8], seed: [UInt8], rounds: UInt64, shouldCancel: () -> Bool = { false }
    ) throws(CryptoError) -> [UInt8] {
        guard key.count == 32 else { throw .invalidDataLength }
        var transformed = key
        defer { zeroize(&transformed) }
        var remaining = rounds
        while remaining > 0 {
            if shouldCancel() { throw .cancelled }
            let chunk = min(remaining, aesKDFRoundsPerCheck)
            try aes256ECBEncrypt(&transformed, key: seed, rounds: chunk)
            remaining -= chunk
        }
        return sha256(transformed)
    }
}
