// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit

/// One save at a time in this process. File coordination does not give that: NSFileCoordinator.h exempts "different
/// instances instantiated with the same NSFilePresenter" from waiting for one another, and every save takes the open
/// vault's presenter. Two of them could then interleave, and one report a save that the other undid (review round 1 of
/// #277). Between processes (the AutoFill extension, later) the coordinator does it.
///
/// One for all vaults, not one per file: a file has several names (symbolic link, `/private`, moved while open), one
/// vault is open at a time, and the key derivation runs before the exclusion is taken. The cost: a save stuck in a
/// provider that does not answer keeps every later save waiting, those of another vault included.
///
/// Always taken before the coordination, never inside one, and an open's read never takes it: no cycle.
final class SaveExclusion: @unchecked Sendable {
    static let shared = SaveExclusion()

    /// Recursive only so that a nested access is an error rather than a deadlock.
    private let lock = NSRecursiveLock()
    /// Guarded by `lock`.
    private var isHeld = false
    private let onWait: @Sendable () -> Void

    /// `onWait`: another save holds the exclusion and this one is about to wait (tests order threads with it).
    init(onWait: @escaping @Sendable () -> Void = {}) {
        self.onWait = onWait
    }

    /// Waits for the save under way, if any, then runs `body`. It blocks its thread: neither the
    /// main one nor one of Swift's cooperative pool, so on a Dispatch queue.
    func run<Value>(_ body: () throws(VaultWriteError) -> Value) throws(VaultWriteError) -> Value {
        assert(!Thread.isMainThread, "a save waits for other saves and for the provider")
        if !lock.try() {
            onWait()
            lock.lock()
        }
        defer { lock.unlock() }
        guard !isHeld else { throw .access(.failed("nested access")) }
        isHeld = true
        defer { isHeld = false }
        return try body()
    }
}
