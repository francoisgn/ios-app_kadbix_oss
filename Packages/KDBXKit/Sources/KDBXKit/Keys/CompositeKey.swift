// SPDX-License-Identifier: MPL-2.0

/// Why a composite key cannot be built.
public enum CompositeKeyError: Error, Equatable, Sendable {
    /// Neither a password nor a key file was given.
    case noComponent
}

/// The composite (master) key of a database: an optional password and an optional key file, at least one.
///
/// R = SHA-256 of the concatenation, in order, of SHA-256(UTF-8 password) and the key-file key, each only when
/// present (docs/specs/README.md §1.2, https://keepass.info/help/kb/kdbx.html; KDBX-NOTES G3). Key-provider and
/// Windows-account components are not supported. Only R is kept.
public struct CompositeKey: Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    /// R, wiped when the last copy of this value goes.
    let secret: SecretBytes
    /// R, the 32-byte input of the KDF.
    var rawKey: [UInt8] { secret.bytes }

    /// Never shows the key (AGENTS.md §3.8).
    public var description: String { "CompositeKey" }
    /// Same as `description`.
    public var debugDescription: String { description }
    /// No children, so `dump` and debuggers that use the mirror do not show the key.
    public var customMirror: Mirror { Mirror(self, children: [], displayStyle: .struct) }

    /// Builds the composite key. An empty password is a component, distinct from `nil` (docs/agents/LESSONS.md K11):
    /// it contributes SHA-256 of zero bytes. The password is hashed as its UTF-8 bytes, without normalisation.
    public init(password: String?, keyFile: KeyFile?) throws(CompositeKeyError) {
        guard password != nil || keyFile != nil else { throw .noComponent }
        // At most two 32-byte components, reserved first: the second one must not move the password's hash.
        var components = [UInt8]()
        components.reserveCapacity(2 * 32)
        defer { PlatformCrypto.zeroizeUnshared(&components) }
        if let password {
            var passwordBytes = Array(password.utf8)
            var passwordHash = PlatformCrypto.sha256(passwordBytes)
            defer {
                PlatformCrypto.zeroize(&passwordBytes)
                PlatformCrypto.zeroize(&passwordHash)
            }
            components.appendReserved(contentsOf: passwordHash)
        }
        if let keyFile {
            components.appendReserved(contentsOf: keyFile.secret.bytes)
        }
        secret = SecretBytes(PlatformCrypto.sha256(components))
    }
}
