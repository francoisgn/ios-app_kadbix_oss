// SPDX-License-Identifier: MPL-2.0
import Foundation
import Observation

/// State of the first screen: a chosen file, its password, then the opened outline or why it did not open.
@MainActor
@Observable
final class UnlockModel {
    enum Phase: Equatable {
        case noFile
        case locked
        case opening
        case opened(DatabaseOutline)
        case failed(DatabaseOpenError)
    }

    /// Reads and opens a file with a password; runs off the main actor. Injected so tests can drive the phases.
    typealias Opener = @Sendable (URL, String) async -> Result<DatabaseOutline, DatabaseOpenError>

    private(set) var fileURL: URL?
    private(set) var phase = Phase.noFile
    var password = ""
    /// The open in progress, if any (tests await it).
    private(set) var openTask: Task<Void, Never>?
    private let open: Opener

    init(open: @escaping Opener = UnlockModel.openFile) {
        self.open = open
    }

    /// The file the user picked in the Files app (ADR 0004: storage through the Files app, any provider).
    func choose(_ url: URL) {
        lock()
        fileURL = url
        phase = .locked
    }

    /// Opens the chosen file off the main actor; the password leaves the field as soon as it is used.
    func unlock() {
        guard let url = fileURL, phase != .opening else { return }
        let password = password
        self.password = ""
        phase = .opening
        let open = open
        openTask = Task {
            // The engine polls `Task.isCancelled` of the task it runs on: cancelling this one cancels that one.
            let work = Task.detached(priority: .userInitiated) { await open(url, password) }
            let result = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
            // A lock (or another file) came first: the late result must not replace that state.
            guard !Task.isCancelled else { return }
            switch result {
            case .success(let outline): phase = .opened(outline)
            case .failure(let error): phase = .failed(error)
            }
        }
    }

    /// Forgets the opened database and stops an open in progress.
    func lock() {
        openTask?.cancel()
        openTask = nil
        password = ""
        phase = fileURL == nil ? .noFile : .locked
    }

    /// The app's opener: security-scoped read of the file (fileImporter, ADR 0004), then `DatabaseOpener`.
    nonisolated static func openFile(_ url: URL, password: String) async -> Result<DatabaseOutline, DatabaseOpenError> {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data: Data
        do {
            data = try Data(contentsOf: url, options: .mappedIfSafe)
        } catch {
            return .failure(.unreadable)
        }
        return Result { () throws(DatabaseOpenError) in
            try DatabaseOpener.open(data, password: password, options: DatabaseOpener.options())
        }
    }
}
