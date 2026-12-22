// SPDX-License-Identifier: MPL-2.0
import Foundation

/// The one thing the user may do to a save under way: stop waiting for it. Possible until the replace starts, never in
/// the middle of it (docs/lots/LOT-041-write-protocol.md, part 3). `stop()` and `beginReplace()` exclude each other: a
/// save that was stopped writes nothing to the vault file, whenever its thread comes back from the provider.
final class SaveControl: @unchecked Sendable {
    private enum Phase: Equatable { case waiting, stopped(StopReason), replacing }
    /// Who stopped it: the user knows, the end of the background time must be told.
    enum StopReason: Equatable, Sendable { case user, timeUp }

    /// Guards the three below: the save's thread and the main actor meet here.
    private let lock = NSLock()
    private var phase = Phase.waiting
    private var coordinator: NSFileCoordinator?
    private var onStop: (@Sendable () -> Void)?
    private let onReplace: @Sendable () -> Void

    /// `onReplace`: the replace starts, the save can no longer be stopped; called on the save's thread.
    init(onReplace: @escaping @Sendable () -> Void = {}) {
        self.onReplace = onReplace
    }

    var isStopped: Bool { stopReason != nil }

    /// Nil while it was not stopped.
    var stopReason: StopReason? {
        lock.withLock { if case .stopped(let reason) = phase { reason } else { nil } }
    }

    /// Stops a save that has not started to replace the file; false when it is too late.
    @discardableResult
    func stop(_ reason: StopReason = .user) -> Bool {
        let stopped = lock.withLock { () -> (NSFileCoordinator?, (@Sendable () -> Void)?)? in
            guard phase == .waiting else { return nil }
            phase = .stopped(reason)
            defer { onStop = nil }
            return (coordinator, onStop)
        }
        guard let stopped else { return false }
        // "From any thread" (NSFileCoordinator.h). A provider may still hold the thread: `value(of:)` does not wait for it.
        stopped.0?.cancel()
        stopped.1?()
        return true
    }

    /// The save is about to wait for the file with `coordinator`; false when it was stopped first.
    func willWait(with coordinator: NSFileCoordinator) -> Bool {
        lock.withLock {
            self.coordinator = coordinator
            if case .stopped = phase { return false }
            return true
        }
    }

    /// The save is about to write over the vault file; false when it was stopped first. True again for the write that
    /// puts the previous bytes back.
    func beginReplace() -> Bool {
        let (may, starts) = lock.withLock { () -> (Bool, Bool) in
            defer { if phase == .waiting { phase = .replacing } }
            if case .stopped = phase { return (false, false) }
            return (true, phase == .waiting)
        }
        if starts { onReplace() }
        return may
    }

    /// What `work` gives, or nil as soon as the save is stopped: a provider that does not answer holds the save's
    /// thread, not the user.
    func value<Value: Sendable>(of work: @escaping @Sendable () async -> Value) async -> Value? {
        let answer = VaultProbe.FirstAnswer<Value?>()
        return await withCheckedContinuation { continuation in
            answer.set(continuation)
            let isStopped = lock.withLock { () -> Bool in
                onStop = { answer.resume(with: nil) }
                if case .stopped = phase { return true }
                return false
            }
            if isStopped { return answer.resume(with: nil) }
            Task {
                let value = await work()
                answer.resume(with: self.isStopped ? nil : value)
            }
        }
    }
}
