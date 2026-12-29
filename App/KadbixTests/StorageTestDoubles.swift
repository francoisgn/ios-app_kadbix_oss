// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit
import Observation
import Testing
@testable import Kadbix

/// What the storage tests share: other users of the vault file, played by real file coordinators and presenters of this
/// process (coordinators wait for one another inside one process as they do between two).
enum StorageTests {
    /// Longest wait for something that must happen: a loaded Mac is slow (#122).
    static let patience = 30.0
    /// How long to watch for something that must not happen.
    static let pause = 0.3

    /// Waits until `condition`, which reads observed state only, holds: read again each time that state changes, with no loop on
    /// `Task.yield()` (`TestEvent`). Cancelled first (the test's time limit), it records what never came.
    @MainActor
    static func until(_ what: String, _ condition: @MainActor () -> Bool) async {
        while !condition() {
            let (changed, change) = AsyncStream<Void>.makeStream()
            // Told just before the change, on the main actor: this wait goes on after it.
            withObservationTracking { _ = condition() } onChange: { change.finish() }
            for await _ in changed {}
            if Task.isCancelled, !condition() {
                Issue.record("never came: \(what)")
                return
            }
        }
    }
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

/// Another program with the file open and changes of its own: asked to save them, it writes them then answers. It logs
/// what it is asked.
final class EditingPresenter: NSObject, NSFilePresenter, @unchecked Sendable {
    let presentedItemURL: URL?
    let presentedItemOperationQueue = OperationQueue()
    let log = EventLog()
    private let changes: Data

    init(_ url: URL, changes: Data) {
        presentedItemURL = url
        self.changes = changes
        super.init()
        NSFileCoordinator.addFilePresenter(self)
    }

    func remove() { NSFileCoordinator.removeFilePresenter(self) }

    func savePresentedItemChanges(completionHandler: @escaping @Sendable ((any Error)?) -> Void) {
        log.add("asked to save")
        do {
            if let presentedItemURL { try changes.write(to: presentedItemURL, options: .atomic) }
            completionHandler(nil)
        } catch {
            completionHandler(error)
        }
    }

    func accommodatePresentedItemDeletion(completionHandler: @escaping @Sendable ((any Error)?) -> Void) {
        log.add("told of a deletion")
        completionHandler(nil)
    }
}

/// Another program renaming the file under coordination: it holds the file from `init`, and renames it at `finish`.
final class OtherMover: @unchecked Sendable {
    private let release = DispatchSemaphore(value: 0)
    private let log = EventLog()

    init(holding url: URL, thenMovingTo destination: URL) async throws {
        DispatchQueue.global().async { [self] in
            let coordinator = NSFileCoordinator(filePresenter: nil)
            var error: NSError?
            coordinator.coordinate(
                writingItemAt: url, options: .forMoving, writingItemAt: destination, options: .forReplacing, error: &error
            ) { source, target in
                log.add("holding")
                _ = release.wait(timeout: .now() + StorageTests.patience)
                guard (try? FileManager.default.moveItem(at: source, to: target)) != nil else { return }
                coordinator.item(at: source, didMoveTo: target)
                log.add("moved")
            }
        }
        try #require(await log.wait(for: "holding"))
    }

    func finish() async -> Bool {
        release.signal()
        return await log.wait(for: "moved")
    }
}

/// A meeting point between two threads: `signal` before or after `wait`, in any order. A wait that nobody ends gives up
/// after `patience` and says so.
final class Meeting: @unchecked Sendable {
    private let semaphore = DispatchSemaphore(value: 0)
    private let name: String

    init(_ name: String) { self.name = name }
    func signal() { semaphore.signal() }
    func wait() {
        if semaphore.wait(timeout: .now() + StorageTests.patience) == .timedOut { Issue.record("nobody came: \(name)") }
    }
}

/// Something a test waits for, that any thread signals, before or after the wait and as often as it happens. The signal wakes
/// the waits; a loop on `Task.yield()` instead keeps the main thread and the task pool busy until then (#313).
final class TestEvent: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    private var waits: [(count: Int, wake: AsyncStream<Void>.Continuation)] = []

    func signal() {
        lock.withLock {
            count += 1
            for wait in waits where wait.count <= count { wait.wake.finish() }
            waits.removeAll { $0.count <= count }
        }
    }

    /// Waits until it was signalled `wanted` times; false when the test was cancelled first (its time limit).
    @MainActor
    func wait(for wanted: Int = 1) async -> Bool {
        let (signalled, wake) = AsyncStream<Void>.makeStream()
        lock.withLock {
            if count >= wanted { wake.finish() } else { waits.append((wanted, wake)) }
        }
        // A stream ends with the task that reads it.
        for await _ in signalled {}
        return lock.withLock { count >= wanted }
    }
}

/// The app's vault file with stops between the steps of a save, so a test decides how two saves interleave.
final class SteppedVaultFile: KDBXKit.VaultFile {
    private let file: CoordinatedVaultFile
    private let beforeAccess: () -> Void
    private let afterCompare: () -> Void
    private let afterReplace: () -> Void
    private var reads = 0
    private var replaces = 0

    init(
        _ file: CoordinatedVaultFile, beforeAccess: @escaping () -> Void = {}, afterCompare: @escaping () -> Void,
        afterReplace: @escaping () -> Void = {}
    ) {
        self.file = file
        self.beforeAccess = beforeAccess
        self.afterCompare = afterCompare
        self.afterReplace = afterReplace
    }

    func withExclusiveAccess<T>(_ body: () throws(VaultWriteError) -> T) throws(VaultWriteError) -> T {
        beforeAccess()
        return try file.withExclusiveAccess(body)
    }

    func read() throws(VaultStorageError) -> VaultFileSnapshot {
        let snapshot = try file.read()
        reads += 1
        if reads == 1 { afterCompare() }
        return snapshot
    }

    func replace(with contents: Data) throws(VaultStorageError) {
        try file.replace(with: contents)
        replaces += 1
        if replaces == 1 { afterReplace() }
    }
}
