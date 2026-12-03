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

    private(set) var fileURL: URL?
    private(set) var phase = Phase.noFile
    var password = ""
    private var task: Task<Void, Never>?

    /// The file the user picked in the Files app (ADR 0004: storage through the Files app, any provider).
    func choose(_ url: URL) {
        lock()
        fileURL = url
        phase = .locked
    }

    /// Reads and opens the file off the main actor; the password is cleared from the field once used.
    func unlock() {
        guard let url = fileURL, phase != .opening else { return }
        let password = password
        self.password = ""
        phase = .opening
        task = Task {
            // The engine polls `Task.isCancelled` of the task it runs on: cancelling this one cancels that one.
            let work = Task.detached(priority: .userInitiated) { Self.open(url, password: password) }
            let result = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
            guard !Task.isCancelled else { return }
            switch result {
            case .success(let outline): phase = .opened(outline)
            case .failure(let error): phase = .failed(error)
            }
        }
    }

    /// Forgets the opened database and stops an open in progress.
    func lock() {
        task?.cancel()
        task = nil
        password = ""
        phase = fileURL == nil ? .noFile : .locked
    }

    nonisolated private static func open(_ url: URL, password: String) -> Result<DatabaseOutline, DatabaseOpenError> {
        // Files outside the app's container are security-scoped (fileImporter, ADR 0004).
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
