// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit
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

    /// What unlocks a vault: the typed password and the chosen key file, if any (its location, never its content).
    struct Credentials: Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
        var password: String
        var keyFile: URL?

        /// Never shows the password (AGENTS.md §3.8), like `CompositeKey` and `KeyFile`.
        var description: String { "Credentials(keyFile: \(keyFile != nil))" }
        var debugDescription: String { description }
        /// `dump` and debuggers that use the mirror see no password either.
        var customMirror: Mirror { Mirror(self, children: ["hasKeyFile": keyFile != nil], displayStyle: .struct) }
    }

    /// Reads and opens a file with credentials; runs off the main actor. Injected so tests can drive the phases.
    typealias Opener = @Sendable (URL, Credentials) async -> Result<DatabaseOutline, DatabaseOpenError>

    private(set) var fileURL: URL?
    /// The key file chosen for this vault (LOT-023 part 2), kept when the vault locks.
    private(set) var keyFileURL: URL?
    /// The key file remembered for this vault could not be found: the screen asks for it again.
    private(set) var rememberedKeyFileMissing = false
    private(set) var phase = Phase.noFile
    var password = ""
    /// The open in progress, if any (tests await it).
    private(set) var openTask: Task<Void, Never>?
    private let open: Opener

    init(open: @escaping Opener = UnlockModel.openFile) {
        self.open = open
    }

    /// The file the user picked in the Files app (ADR 0004: storage through the Files app, any provider).
    func choose(_ url: URL, keyFile: URL? = nil) {
        lock()
        fileURL = url
        keyFileURL = keyFile
        rememberedKeyFileMissing = false
        phase = .locked
    }

    /// The key file remembered for `vault`, once resolved (nil: not found). Ignored when another vault was chosen
    /// meanwhile, when the user already chose a key file, or once an unlock started.
    func offerRememberedKeyFile(_ url: URL?, for vault: URL) {
        guard fileURL == vault, keyFileURL == nil, phase == .locked else { return }
        if let url { keyFileURL = url } else { rememberedKeyFileMissing = true }
    }

    /// Chooses or removes the key file; a failure shown for the previous one is cleared.
    func setKeyFile(_ url: URL?) {
        guard phase != .opening else { return }
        keyFileURL = url
        rememberedKeyFileMissing = false
        if case .failed = phase { phase = .locked }
    }

    /// Opens the chosen file off the main actor; the password leaves the field as soon as it is used.
    func unlock() {
        guard let url = fileURL, phase != .opening else { return }
        let credentials = Credentials(password: password, keyFile: keyFileURL)
        self.password = ""
        phase = .opening
        let open = open
        openTask = Task {
            // The engine polls `Task.isCancelled` of the task it runs on: cancelling this one cancels that one.
            let work = Task.detached(priority: .userInitiated) { await open(url, credentials) }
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
    nonisolated static func openFile(_ url: URL, credentials: Credentials) async -> Result<DatabaseOutline, DatabaseOpenError> {
        var keyFile: KeyFile?
        if let keyURL = credentials.keyFile {
            let scoped = keyURL.startAccessingSecurityScopedResource()
            defer { if scoped { keyURL.stopAccessingSecurityScopedResource() } }
            do {
                keyFile = try KeyFile(contentsOf: keyURL)
            } catch {
                return .failure(DatabaseOpenError(keyFile: error))
            }
        }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data: Data
        do {
            data = try Data(contentsOf: url, options: .mappedIfSafe)
        } catch {
            return .failure(.unreadable)
        }
        return Result { () throws(DatabaseOpenError) in
            try DatabaseOpener.open(data, password: credentials.password, keyFile: keyFile, options: DatabaseOpener.options())
        }
    }
}
