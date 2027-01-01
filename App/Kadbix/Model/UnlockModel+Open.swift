// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit

/// Reading and opening the chosen file, and what the unlock screen shows of it.
extension UnlockModel {
    /// Why biometric unlock did not happen, said on the screen (#32: "explain why").
    enum BiometricNotice: Equatable, Sendable {
        /// The stored password is gone (re-enrolled, passcode removed): offered again after the next unlock.
        case reset
        /// Locked out, turned off or not allowed for the app right now.
        case unavailable
    }

    /// The app's opener: reads the key file then the vault under file coordination (ADR 0004, #268), then
    /// `DatabaseOpener`. The key derivation starts once the coordination is over: it never keeps another program waiting.
    nonisolated static func openFile(_ url: URL, credentials: Credentials) async -> Result<OpenedVault, DatabaseOpenError> {
        var keyFile: KeyFile?
        if let keyURL = credentials.keyFile {
            switch await readKeyFile(keyURL) {
            case .success(let read): keyFile = read
            case .failure(let error): return .failure(error)
            }
        }
        let snapshot: VaultFileSnapshot
        switch await vaultFile(url) {
        case .success(let read): snapshot = read
        case .failure(let error): return .failure(error)
        }
        return Result { () throws(DatabaseOpenError) in
            let options = DatabaseOpener.options()
            let (database, key) = try DatabaseOpener.openWithKey(
                snapshot.contents, password: credentials.password, keyFile: keyFile, options: options)
            return OpenedVault(
                database: database,
                saving: VaultSaveContext(key: key, openOptions: options, fingerprint: VaultFingerprint(snapshot)))
        }
    }

    /// Reads a key file under file coordination.
    nonisolated static func readKeyFile(_ url: URL) async -> Result<KeyFile, DatabaseOpenError> {
        switch await read(url, { url in Result { () throws(KeyFileError) in try KeyFile(contentsOf: url) } }) {
        case .success(.success(let read)): .success(read)
        case .success(.failure(let error)): .failure(DatabaseOpenError(keyFile: error))
        case .failure(.cancelled): .failure(.cancelled)
        case .failure(.access): .failure(.keyFileUnreadable)
        }
    }

    /// `CoordinatedRead.run` as a result.
    nonisolated private static func read<Value: Sendable>(
        _ url: URL, _ body: @escaping @Sendable (URL) -> Value
    ) async -> Result<Value, CoordinatedRead.Failure> {
        do throws(CoordinatedRead.Failure) {
            return .success(try await CoordinatedRead.run(url, body))
        } catch {
            return .failure(error)
        }
    }

    /// The eye button. The master password always hides after 30 s, also when Settings shows an entry's hidden values
    /// until tapped again (docs/DECISIONS.md unlock.reveal_limit).
    func toggleReveal(at now: ContinuousClock.Instant = .now) {
        reveal.toggle(.password, mode: .temporary, at: now)
    }

    /// The vault screen's title (#114): the open database's title, else the chosen file's name.
    var title: String {
        if case .opened(let outline) = phase { return outline.title(fileURL: fileURL) }
        return fileURL.map(Self.fileName) ?? ""
    }

    /// What a vault is called while it is locked.
    static func fileName(_ url: URL) -> String { url.deletingPathExtension().lastPathComponent }

    /// Reads the open vault's file again and opens it with the vault's own key: what a merge compares with (#41).
    typealias Reread = @Sendable (URL, VaultSaveContext) async -> Result<OpenedVault, DatabaseOpenError>

    /// `Reread` in the app.
    nonisolated static func reread(_ url: URL, with context: VaultSaveContext) async -> Result<OpenedVault, DatabaseOpenError> {
        let snapshot: VaultFileSnapshot
        switch await vaultFile(url) {
        case .success(let read): snapshot = read
        case .failure(let error): return .failure(error)
        }
        do {
            let database = try KDBXDatabase.open(snapshot.contents, key: context.key, options: context.openOptions)
            var saving = context
            saving.fingerprint = VaultFingerprint(snapshot)
            return .success(OpenedVault(database: database, saving: saving))
        } catch {
            return .failure(DatabaseOpenError(error))
        }
    }

    /// The bytes of a vault's file, under file coordination.
    nonisolated private static func vaultFile(_ url: URL) async -> Result<VaultFileSnapshot, DatabaseOpenError> {
        switch await read(url, { url in Result { () throws(DatabaseOpenError) in try VaultFileSnapshot(opening: url) } }) {
        case .success(let read): read
        case .failure(.cancelled): .failure(.cancelled)
        case .failure(.access): .failure(.unreadable)
        }
    }
}
