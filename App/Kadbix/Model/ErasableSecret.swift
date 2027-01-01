// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit

/// A secret on its way to the thread that needs it. A storage service can hold that thread for as long as it likes: the secret
/// is then erased from here by a stop or a lock, not kept by what waits. Whoever waits keeps this holder, never the secret.
final class ErasableSecret<Secret: Sendable>: @unchecked Sendable {
    /// Guards the two below: the main actor erases, the thread that uses the secret takes it.
    private let lock = NSLock()
    private var secret: Secret?
    private var isClosed = false

    /// Nil: made later, and given to `hold`.
    init(_ secret: Secret? = nil) { self.secret = secret }

    /// Keeps a secret made meanwhile; false when it was erased first: it is then not kept.
    func hold(_ made: Secret) -> Bool {
        lock.withLock { () -> Bool in
            guard !isClosed else { return false }
            secret = made
            return true
        }
    }

    /// The secret, once; nil when it was erased, or taken before.
    func take() -> Secret? {
        lock.withLock { () -> Secret? in
            defer { secret = nil }
            return secret
        }
    }

    /// For good: nothing is held after that.
    func erase() {
        lock.withLock {
            secret = nil
            isClosed = true
        }
    }

    /// Nothing is held: erased, taken, or not made yet.
    var isErased: Bool { lock.withLock { secret == nil } }
}

/// The typed password on its way to the key. A key file is read first.
typealias TypedPassword = ErasableSecret<String>

/// The key of a vault being created, from the encryption until its file is there to be decrypted.
typealias NewVaultKey = ErasableSecret<CompositeKey>
