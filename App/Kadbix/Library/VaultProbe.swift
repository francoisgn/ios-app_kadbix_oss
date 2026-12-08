// SPDX-License-Identifier: MPL-2.0
import Foundation

/// Whether a vault of "My Vaults" can be opened now (docs/DECISIONS.md ui.home).
enum VaultReachability: Equatable, Sendable {
    /// Not checked yet.
    case unknown
    /// A readable copy is on the device.
    case available
    /// In iCloud, not downloaded: opening downloads it (needs the network).
    case inCloud
    /// Cannot be opened from its bookmark.
    case unreachable(UnreachableReason)

    enum UnreachableReason: Equatable, Sendable {
        /// The bookmark no longer resolves, or the file is gone (moved, renamed, deleted, provider removed).
        case notFound
        /// The system refused access (permission withdrawn).
        case noPermission
        /// The provider did not answer in time.
        case timedOut
    }
}

/// Bookmarks and reachability of vault files. Sources: Apple, "Providing access to directories" (UIKit): on iOS a
/// bookmark of a security-scoped URL is made with `.minimalBookmark` while access is held, and resolves with
/// `URL(resolvingBookmarkData:bookmarkDataIsStale:)`; a stale bookmark is made again. Resource keys:
/// `isUbiquitousItemKey`, `ubiquitousItemDownloadingStatusKey` (current, downloaded, notDownloaded),
/// `contentModificationDateKey`, `fileSizeKey` (Foundation). Reading values never downloads the file.
enum VaultProbe {
    struct Result: Equatable, Sendable {
        var reachability: VaultReachability
        var modified: Date?
        var size: Int64?
        /// A fresh bookmark when the stored one was stale.
        var refreshedBookmark: Data?
    }

    /// How long a probe may take before the vault shows "timed out" (a provider extension can hang).
    static let timeout = Duration.seconds(10)

    /// The state shown, from what the system reported.
    static func classify(
        resolved: Bool, scoped: Bool, reachable: Bool, ubiquitous: URLUbiquitousItemDownloadingStatus?
    ) -> VaultReachability {
        guard resolved else { return .unreachable(.notFound) }
        guard scoped else { return .unreachable(.noPermission) }
        if ubiquitous == .notDownloaded { return .inCloud }
        return reachable ? .available : .unreachable(.notFound)
    }

    /// Describes a file the user just picked or opened, with its bookmark (call while the URL is accessible).
    static func vaultFile(for url: URL) throws -> VaultFile {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let bookmark = try url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
        let values = try? url.resourceValues(forKeys: [
            .contentModificationDateKey, .fileSizeKey, .isUbiquitousItemKey
        ])
        // Where it lives, as the user sees it: the folder's localised name (`localizedNameKey`), not the volume's.
        let folder = try? url.deletingLastPathComponent().resourceValues(forKeys: [.localizedNameKey]).localizedName
        return VaultFile(
            key: url.standardizedFileURL.path(percentEncoded: false), bookmark: bookmark, name: url.lastPathComponent,
            location: folder, modified: values?.contentModificationDate,
            size: values?.fileSize.map(Int64.init), isCloud: values?.isUbiquitousItem ?? false)
    }

    /// A bookmark of a file the user picked (a key file): its location only, made while the URL is accessible.
    static func bookmark(for url: URL) throws -> Data {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        return try url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    /// Checks a stored bookmark, within `timeout`. A bookmark whose previous probe is still blocked answers "timed
    /// out" at once instead of blocking another thread (blocked provider calls would otherwise pile up).
    /// `limit`: `timeout` in the app; tests that resolve real files on a loaded machine pass a longer one (#122).
    static func check(_ bookmark: Data, limit: Duration = timeout) async -> Result {
        let timedOut = Result(reachability: .unreachable(.timedOut))
        guard inFlight.begin(bookmark) else { return timedOut }
        return await withTimeout(limit, fallback: timedOut) {
            defer { inFlight.end(bookmark) }
            return probe(bookmark)
        }
    }

    /// What resolving a bookmark gave.
    enum Resolution: Equatable, Sendable {
        case url(URL)
        case notFound
        case timedOut
    }

    /// Resolves a bookmark to open its vault, within `timeout` (a provider can hang in resolution too).
    static func resolve(_ bookmark: Data, limit: Duration = timeout) async -> Resolution {
        guard inFlight.begin(bookmark) else { return .timedOut }
        return await withTimeout(limit, fallback: .timedOut) {
            defer { inFlight.end(bookmark) }
            var stale = false
            guard let url = try? URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &stale) else { return .notFound }
            return .url(url)
        }
    }

    /// Runs blocking `work` and answers with its result, or `fallback` once `limit` passes, whichever comes first.
    /// The work runs on a Dispatch global queue, never on Swift's cooperative pool (blocked provider calls cannot be
    /// cancelled); the timer runs on its own serial queue, so it fires even when every worker thread is blocked
    /// (the global pool stops growing at 64: review rounds 2 and 3). A late result is dropped; the blocked call ends on
    /// its own.
    static func withTimeout<Value: Sendable>(
        _ limit: Duration, fallback: Value, _ work: @escaping @Sendable () -> Value
    ) async -> Value {
        let answer = FirstAnswer<Value>()
        return await withCheckedContinuation { continuation in
            answer.set(continuation)
            DispatchQueue.global(qos: .utility).async { answer.resume(with: work()) }
            let (seconds, attoseconds) = limit.components
            let delay = Double(seconds) + Double(attoseconds) / 1e18
            timerQueue.asyncAfter(deadline: .now() + delay) { answer.resume(with: fallback) }
        }
    }

    /// Timers only: never blocked by work.
    private static let timerQueue = DispatchQueue(label: "Kadbix.VaultProbe.timer", qos: .utility)

    /// Bookmarks whose probe or resolution is running (possibly blocked in a provider call).
    private static let inFlight = InFlight()

    private final class InFlight: @unchecked Sendable {
        private let lock = NSLock()
        private var running: Set<Data> = []

        /// False when a probe of this bookmark is already running.
        func begin(_ bookmark: Data) -> Bool { lock.withLock { running.insert(bookmark).inserted } }
        func end(_ bookmark: Data) { _ = lock.withLock { running.remove(bookmark) } }
    }

    /// Resumes a continuation with the first answer only.
    private final class FirstAnswer<Value: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Value, Never>?

        func set(_ continuation: CheckedContinuation<Value, Never>) {
            lock.withLock { self.continuation = continuation }
        }

        func resume(with value: Value) {
            let pending = lock.withLock { () -> CheckedContinuation<Value, Never>? in
                defer { continuation = nil }
                return continuation
            }
            pending?.resume(returning: value)
        }
    }

    private static func probe(_ bookmark: Data) -> Result {
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &stale) else {
            return Result(reachability: classify(resolved: false, scoped: false, reachable: false, ubiquitous: nil))
        }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        // Files in the app's own container need no scope; only a refusal on an outside file is "no permission".
        let inContainer = url.path(percentEncoded: false).hasPrefix(URL.homeDirectory.path(percentEncoded: false))
            || url.path(percentEncoded: false).hasPrefix(FileManager.default.temporaryDirectory.path(percentEncoded: false))
        let values = try? url.resourceValues(forKeys: [
            .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey, .contentModificationDateKey, .fileSizeKey
        ])
        let reachable = (try? url.checkResourceIsReachable()) ?? false
        let ubiquitous = values?.isUbiquitousItem == true ? values?.ubiquitousItemDownloadingStatus : nil
        let refreshed = stale ? try? url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil) : nil
        return Result(
            reachability: classify(resolved: true, scoped: scoped || inContainer, reachable: reachable, ubiquitous: ubiquitous),
            modified: values?.contentModificationDate, size: values?.fileSize.map(Int64.init), refreshedBookmark: refreshed)
    }
}
