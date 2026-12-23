// SPDX-License-Identifier: MPL-2.0
import Foundation

/// Access to a file outside the app's container, given by the document picker or a bookmark. Every start has its stop:
/// leaked access stops the app from using further bookmarks until it is relaunched (Apple,
/// `startAccessingSecurityScopedResource()`; docs/research/PLATFORM.md §4). A start that answers false gave nothing to
/// stop: the file may still be readable (the app's own container), so the caller goes on and the read decides.
struct SecurityScope: Sendable {
    let start: @Sendable (URL) -> Bool
    let stop: @Sendable (URL) -> Void

    static let system = SecurityScope(
        start: { $0.startAccessingSecurityScopedResource() }, stop: { $0.stopAccessingSecurityScopedResource() })

    /// Runs `body` with access to `url`, given back whatever happens.
    func access<Value, Failure: Error>(_ url: URL, _ body: () throws(Failure) -> Value) throws(Failure) -> Value {
        let started = start(url)
        defer { if started { stop(url) } }
        return try body()
    }
}
