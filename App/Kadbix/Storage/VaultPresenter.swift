// SPDX-License-Identifier: MPL-2.0
import Foundation

/// Presents the vault's file while it is open (docs/research/PLATFORM.md §4): another program that writes it is heard,
/// and a move is followed. What it hears is a hint, never a decision: some providers do not tell presenters (Dropbox,
/// OneDrive, same section), so each save still compares the file's content (`storage.conflict_rule`). Our own
/// coordinated writes take it as their presenter (`CoordinatedVaultFile`), so they neither wait for it nor reach it.
final class VaultPresenter: NSObject, NSFilePresenter, @unchecked Sendable {
    /// A queue of its own, never blocked: another program waits for the answers given on it.
    let presentedItemOperationQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        return queue
    }()

    private struct Registration {
        /// The access to the file was granted, and so must be given back.
        let scoped: Bool
    }

    /// The security-scoped URL, whose access is held while presenting.
    private let url: URL
    private let scope: SecurityScope
    private let onChange: @Sendable () -> Void
    /// Guards the two below: the system asks from its own threads.
    private let lock = NSLock()
    private var current: URL
    /// Set while presenting.
    private var presenting: Registration?

    /// Registered with the system, between `start` and `stop`.
    var isPresenting: Bool { lock.withLock { presenting != nil } }

    var presentedItemURL: URL? { lock.withLock { current } }

    /// `onChange`: another program changed, replaced, moved or deleted the file; called on the presenter's queue.
    init(url: URL, scope: SecurityScope = .system, onChange: @escaping @Sendable () -> Void) {
        self.url = url
        self.scope = scope
        self.onChange = onChange
        current = url
    }

    /// The system keeps a registered presenter alive: every `start` needs its `stop`.
    func start() {
        let starts = lock.withLock {
            guard presenting == nil else { return false }
            presenting = Registration(scoped: scope.start(url))
            return true
        }
        if starts { NSFileCoordinator.addFilePresenter(self) }
    }

    func stop() {
        guard let stopped = lock.withLock({ defer { presenting = nil }; return presenting }) else { return }
        NSFileCoordinator.removeFilePresenter(self)
        if stopped.scoped { scope.stop(url) }
    }

    func presentedItemDidChange() { onChange() }

    /// Followed, so that what happens next to the file is still heard, and said: a save to the old place would fail.
    func presentedItemDidMove(to newURL: URL) {
        lock.withLock { current = newURL }
        onChange()
    }

    /// Another program deletes or replaces the file: it goes ahead, the open vault stays in memory.
    func accommodatePresentedItemDeletion(completionHandler: @escaping @Sendable ((any Error)?) -> Void) {
        onChange()
        completionHandler(nil)
    }
}
