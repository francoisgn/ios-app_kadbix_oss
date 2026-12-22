// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import Kadbix

/// What the storage tests share: other users of the vault file, played by real file coordinators and presenters of this
/// process (coordinators wait for one another inside one process as they do between two).
enum StorageTests {
    /// Longest wait for something that must happen: a loaded Mac is slow (#122).
    static let patience = 30.0
    /// How long to watch for something that must not happen.
    static let pause = 0.3
}

/// Counts the starts and stops of security-scoped access.
final class ScopeCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var _started: [URL] = []
    private var _stopped: [URL] = []
    var started: [URL] { lock.withLock { _started } }
    var stopped: [URL] { lock.withLock { _stopped } }

    /// `grants`: what `startAccessingSecurityScopedResource()` answers.
    func scope(grants: Bool = true) -> SecurityScope {
        SecurityScope(
            start: { url in self.lock.withLock { self._started.append(url) }; return grants },
            stop: { url in self.lock.withLock { self._stopped.append(url) } })
    }
}

/// An append-only list shared between threads.
final class EventLog: @unchecked Sendable {
    private let lock = NSLock()
    private var _events: [String] = []
    var events: [String] { lock.withLock { _events } }
    func add(_ event: String) { lock.withLock { _events.append(event) } }

    /// Waits for `event`; false when it did not come.
    func wait(for event: String) async -> Bool {
        for _ in 0..<Int(StorageTests.patience * 50) {
            if events.contains(event) { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return false
    }
}

/// Another program writing the file under coordination: it holds the file from `init` until `finish`.
final class OtherWriter: @unchecked Sendable {
    private let release = DispatchSemaphore(value: 0)
    private let log = EventLog()

    init(holding url: URL, thenWriting contents: Data? = nil) async throws {
        DispatchQueue.global().async { [self] in
            var error: NSError?
            NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: url, options: [], error: &error) { granted in
                log.add("holding")
                _ = release.wait(timeout: .now() + StorageTests.patience)
                if let contents { try? contents.write(to: granted, options: .atomic) }
            }
            log.add("done")
        }
        try #require(await log.wait(for: "holding"))
    }

    func finish() async -> Bool {
        release.signal()
        return await log.wait(for: "done")
    }
}

/// A presenter of the file that refuses to let others at it: the file coordinator then reports its error, as it does
/// when a provider fails (NSFileCoordinator.h: "If an NSFilePresenter signals failure then waiting will fail").
final class RefusingPresenter: NSObject, NSFilePresenter, @unchecked Sendable {
    let presentedItemURL: URL?
    let presentedItemOperationQueue = OperationQueue()
    private let error: NSError

    init(_ url: URL, error: NSError) {
        presentedItemURL = url
        self.error = error
        super.init()
        NSFileCoordinator.addFilePresenter(self)
    }

    func remove() { NSFileCoordinator.removeFilePresenter(self) }

    func savePresentedItemChanges(completionHandler: @escaping @Sendable ((any Error)?) -> Void) { completionHandler(error) }
    func accommodatePresentedItemDeletion(completionHandler: @escaping @Sendable ((any Error)?) -> Void) { completionHandler(error) }

    /// NSFileProviderError.serverUnreachable.
    static let unreachable = NSError(domain: "NSFileProviderErrorDomain", code: -1_004)
}
