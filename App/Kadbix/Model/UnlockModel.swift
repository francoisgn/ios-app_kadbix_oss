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
    /// The user chose or removed a key file on this screen: a remembered one arriving later never overrides that.
    private var keyFileSetByUser = false
    /// The password of the last successful unlock, kept only until the session offers (or updates) biometric unlock,
    /// then dropped; never stored or logged (LOT-023 part 3).
    private var biometricCandidate: String?
    /// The biometry offered on this screen for the chosen vault (its password is behind it); nil: none.
    var biometryKind: BiometryKind?
    /// Why biometric unlock did not happen, said on the screen (#32: "explain why").
    enum BiometricNotice: Equatable, Sendable {
        /// The stored password is gone (re-enrolled, passcode removed): offered again after the next unlock.
        case reset
        /// Locked out, turned off or not allowed for the app right now.
        case unavailable
    }

    var biometricNotice: BiometricNotice?
    /// A remembered key file that arrived while an unlock ran: applied if that unlock fails (review round 3).
    private var heldRememberedKeyFile: (result: RememberedKeyFile, vault: URL)?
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
        keyFileSetByUser = false
        heldRememberedKeyFile = nil
        biometryKind = nil
        biometricNotice = nil
        phase = .locked
    }

    /// Hands the password of the last successful unlock to the caller, once.
    func takeBiometricCandidate() -> String? {
        defer { biometricCandidate = nil }
        return biometricCandidate
    }

    /// Unlocks with a password read from the Keychain (biometric unlock); the field is not shown it.
    func unlock(withStoredPassword stored: String) {
        password = stored
        unlock()
    }

    /// What looking up the remembered key file gave.
    enum RememberedKeyFile: Equatable, Sendable {
        case found(URL)
        /// The bookmark no longer resolves: the screen says so.
        case notFound
        /// The provider did not answer in time: nothing is said (it may only be slow).
        case unavailable
    }

    /// The key file remembered for `vault`, once resolved. Ignored when another vault was chosen meanwhile, when the
    /// user chose or removed a key file, or while an unlock runs or after it opened; after a failed unlock it is
    /// still offered (the failure is cleared: the next try uses it).
    func offerRememberedKeyFile(_ result: RememberedKeyFile, for vault: URL) {
        guard fileURL == vault, !keyFileSetByUser, keyFileURL == nil else { return }
        switch phase {
        case .locked, .failed: break
        case .opening:
            heldRememberedKeyFile = (result, vault)
            return
        case .noFile, .opened: return
        }
        switch result {
        case .found(let url):
            keyFileURL = url
            if case .failed = phase { phase = .locked }
        case .notFound:
            rememberedKeyFileMissing = true
        case .unavailable:
            break
        }
    }

    /// Chooses or removes the key file; a failure shown for the previous one is cleared.
    func setKeyFile(_ url: URL?) {
        guard phase != .opening else { return }
        keyFileURL = url
        keyFileSetByUser = true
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
            case .success(let outline):
                // Only a password that opened the vault may be offered for biometric unlock.
                biometricCandidate = credentials.password.isEmpty ? nil : credentials.password
                rememberedKeyFileMissing = false
                heldRememberedKeyFile = nil
                phase = .opened(outline)
            case .failure(let error):
                phase = .failed(error)
                if let held = heldRememberedKeyFile {
                    heldRememberedKeyFile = nil
                    offerRememberedKeyFile(held.result, for: held.vault)
                }
            }
        }
    }

    /// The vault screen's title (#114): the open database's title, else the chosen file's name.
    var title: String {
        if case .opened(let outline) = phase { return outline.title(fileURL: fileURL) }
        return fileURL?.deletingPathExtension().lastPathComponent ?? ""
    }

    /// Forgets the opened database and stops an open in progress.
    func lock() {
        openTask?.cancel()
        openTask = nil
        password = ""
        biometricCandidate = nil
        phase = fileURL == nil ? .noFile : .locked
        // An unlock cancelled while a remembered key file arrived: offer it now.
        if let held = heldRememberedKeyFile {
            heldRememberedKeyFile = nil
            offerRememberedKeyFile(held.result, for: held.vault)
        }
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
