// SPDX-License-Identifier: MPL-2.0
import Foundation

/// The typed password on its way to the key. A key file is read first, and its storage service can hold that read for as long
/// as it likes: the password is then erased by a stop, not kept by what waits.
final class TypedPassword: @unchecked Sendable {
    /// The main actor erases it, the thread that makes the key takes it.
    private let lock = NSLock()
    private var text: String?

    init(_ text: String) { self.text = text }

    /// The password, once; nil when it was erased, or taken before.
    func take() -> String? {
        lock.withLock {
            defer { text = nil }
            return text
        }
    }

    func erase() { lock.withLock { text = nil } }
    var isErased: Bool { lock.withLock { text == nil } }
}
