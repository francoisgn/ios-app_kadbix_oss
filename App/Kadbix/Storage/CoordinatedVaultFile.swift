// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit

/// The user's vault file for the engine's `VaultWriter` (ADR 0004 "Write protocol"; docs/lots/LOT-041-write-protocol.md,
/// part 2): one coordinated write, with the security scope held, around the comparison, the backup, the replace and the
/// read-back. It blocks its thread while it waits for the file, so it is built and used in the background task that
/// saves, never on the main actor. Not to be confused with the app's `VaultFile`, a row's description.
final class CoordinatedVaultFile: KDBXKit.VaultFile {
    /// `.forReplacing`, as LOT-041 and PLATFORM.md §4 say: the file is replaced whole.
    static let writingOptions = NSFileCoordinator.WritingOptions.forReplacing

    private let url: URL
    /// The presenter of the open vault: the coordinator does not ask it to give way, nor tells it of our own write.
    private let presenter: VaultPresenter?
    private let scope: SecurityScope
    /// The URL the coordinator handed in, for the time of the access.
    private var granted: URL?

    init(url: URL, presenter: VaultPresenter?, scope: SecurityScope = .system) {
        self.url = url
        self.presenter = presenter
        self.scope = scope
    }

    func withExclusiveAccess<T>(_ body: () throws(VaultWriteError) -> T) throws(VaultWriteError) -> T {
        try scope.access(url) { () throws(VaultWriteError) in
            var result: Result<T, VaultWriteError>?
            var error: NSError?
            NSFileCoordinator(filePresenter: presenter).coordinate(
                writingItemAt: url, options: Self.writingOptions, error: &error
            ) { url in
                granted = url
                defer { granted = nil }
                result = Result(catching: body)
            }
            guard let result else { throw .access(VaultStorageError(coordination: error)) }
            return try result.get()
        }
    }

    func read() throws(VaultStorageError) -> VaultFileSnapshot {
        try VaultFileSnapshot(coordinated: try grantedURL())
    }

    /// Writes a temporary file and renames it over the vault: on a throw the vault is as it was.
    func replace(with contents: Data) throws(VaultStorageError) {
        let url = try grantedURL()
        do {
            try contents.write(to: url, options: .atomic)
        } catch {
            throw VaultStorageError(error)
        }
    }

    /// Refuses a read or a replace outside the access, which would not be coordinated.
    private func grantedURL() throws(VaultStorageError) -> URL {
        guard let granted else { throw .failed("outside the coordinated access") }
        return granted
    }
}
