// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit

/// Reads a file the user picked through file coordination (ADR 0004 "every read and write goes through
/// `NSFileCoordinator`"; #268), so that it is never read while another program or its provider replaces it.
enum CoordinatedRead {
    enum Failure: Error, Equatable {
        /// The task was cancelled (the user locked, or chose another file): nothing is to be shown.
        case cancelled
        /// The coordination was refused or failed: the provider, or another program that holds the file.
        case access(VaultStorageError)
    }

    /// Waits for the file, then runs `body` with the URL to read. The wait blocks its thread for as long as the provider
    /// takes, so it runs on a Dispatch queue: neither the main thread nor Swift's cooperative pool. Cancelling the task
    /// ends the wait at once (`NSFileCoordinator.cancel()`); once `body` runs it runs to its end, and what it read is
    /// dropped.
    static func run<Value: Sendable>(
        _ url: URL, scope: SecurityScope = .system, _ body: @escaping @Sendable (URL) -> Value
    ) async throws(Failure) -> Value {
        let coordination = Coordination()
        let result = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    continuation.resume(returning: scope.access(url) { coordination.read(url, body) })
                }
            }
        } onCancel: {
            coordination.cancel()
        }
        guard !Task.isCancelled else { throw .cancelled }
        return try result.get()
    }

    /// One coordinator for one read. `cancel()` may be called "from any thread" (NSFileCoordinator.h); everything else
    /// stays on the reading thread: hence `@unchecked Sendable`. The header speaks of active calls only. Cancelled before
    /// the read starts, the read does not run either: observed (iOS 27.3), held by a test, and not relied on, since `run`
    /// checks the task afterwards.
    private final class Coordination: @unchecked Sendable {
        private let coordinator = NSFileCoordinator(filePresenter: nil)

        func cancel() { coordinator.cancel() }

        func read<Value>(_ url: URL, _ body: (URL) -> Value) -> Result<Value, Failure> {
            var value: Value?
            var error: NSError?
            coordinator.coordinate(readingItemAt: url, options: [], error: &error) { value = body($0) }
            if let value { return .success(value) }
            return .failure(.access(VaultStorageError(coordination: error)))
        }
    }
}

extension VaultStorageError {
    /// The error of a coordinator that did not run its block.
    init(coordination error: NSError?) {
        self = error.map(VaultStorageError.init) ?? .failed("file coordination")
    }
}

extension VaultFileSnapshot {
    /// The bytes and date of the file at `url`, the URL a file coordinator handed in.
    /// The bytes are read, never mapped: a mapping stays tied to the file after the coordination ends, when another
    /// program may truncate it or write over it, and Foundation does not say what the app then reads. The cost is one
    /// copy of the file in memory (docs/lots/LOT-041-write-protocol.md, part 2).
    /// At most `maximumBytes` + 1 bytes are loaded (#282): the system closes an app that loads too much. The file is opened
    /// once, measured, then read: one that grows or is replaced in between is still not loaded beyond that. `measured`: a
    /// test's step between the two.
    init(
        coordinated url: URL, maximumBytes: Int = DatabaseOpener.maximumFileBytes, measured: () throws -> Void = {}
    ) throws(VaultStorageError) {
        // A URL keeps the resource values it read once: after a replace the old date would come back.
        var url = url
        url.removeAllCachedResourceValues()
        do {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            guard try handle.seekToEnd() <= UInt64(maximumBytes) else { throw VaultStorageError.tooLarge }
            try measured()
            try handle.seek(toOffset: 0)
            let contents = try handle.read(upToCount: maximumBytes + 1) ?? Data()
            guard contents.count <= maximumBytes else { throw VaultStorageError.tooLarge }
            let date = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            self.init(contents: contents, modificationDate: date)
        } catch {
            throw VaultStorageError(error)
        }
    }
}
