// SPDX-License-Identifier: MPL-2.0

/// Key material or protected plaintext owned by one reference and overwritten with zeros when that reference is released (AGENTS.md §3.8).
///
/// Best effort, like `CryptoBackend.zeroize`: copies read out through `bytes` and still alive at release are not
/// reached (an array shared at that point is copied before the wipe instead of being overwritten in place).
public final class SecretBytes: @unchecked Sendable {
    // Unchecked Sendable: `storage` is written only by `init` and by `wipe()`, which only `deinit` (and tests) call,
    // when no other reference can read it.
    private var storage: [UInt8]

    /// Takes the bytes; the caller should not keep its own copy alive.
    init(_ bytes: consuming [UInt8]) {
        storage = bytes
    }

    deinit {
        wipe()
    }

    /// The secret bytes. Read them without keeping a copy: a copy alive at release is not wiped.
    public var bytes: [UInt8] { storage }

    /// Overwrites the bytes with zeros. Only `deinit` calls it; internal so the tests can see it work.
    func wipe() {
        PlatformCrypto.zeroize(&storage)
    }
}
