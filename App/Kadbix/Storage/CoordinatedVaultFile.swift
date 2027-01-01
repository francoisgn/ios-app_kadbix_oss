// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit

/// The user's vault file for the engine's `VaultWriter` (ADR 0004 "Write protocol"; docs/lots/LOT-041-write-protocol.md,
/// part 2): one save at a time in the app (`SaveExclusion`), and one coordinated write, with the security scope held,
/// around the comparison, the backup, the replace and the read-back. It blocks its thread while it waits for the file:
/// build it and use it on a Dispatch queue, as `CoordinatedRead` does, never on the main actor nor in a plain task (a
/// thread of Swift's cooperative pool must not block). Not to be confused with the app's `VaultFile`, a row's description.
final class CoordinatedVaultFile: KDBXKit.RemovableVaultFile {
    /// Another program with the file open is asked to save its changes first, so that the comparison sees them as a
    /// conflict. Not `.forReplacing`, which tells it that the file is being deleted, and which NSFileCoordinator.h rules
    /// out "when simply updating the contents of a file", an atomic write included (docs/research/PLATFORM.md §4).
    static let writingOptions = NSFileCoordinator.WritingOptions.forMerging

    private let url: URL
    /// The presenter of the open vault: the coordinator does not ask it to give way, nor tells it of our own write.
    private let presenter: VaultPresenter?
    private let scope: SecurityScope
    /// Shared by the whole app; a test passes its own to see who waits.
    let exclusion: SaveExclusion
    /// Lets the user stop the save until the replace; nil: it cannot be stopped.
    private let control: SaveControl?
    /// The URL the coordinator handed in, for the time of the access.
    private var granted: URL?

    init(
        url: URL, presenter: VaultPresenter?, scope: SecurityScope = .system, exclusion: SaveExclusion = .shared,
        control: SaveControl? = nil
    ) {
        self.url = url
        self.presenter = presenter
        self.scope = scope
        self.exclusion = exclusion
        self.control = control
    }

    func withExclusiveAccess<T>(_ body: () throws(VaultWriteError) -> T) throws(VaultWriteError) -> T {
        try exclusion.run { () throws(VaultWriteError) in
            try scope.access(url) { () throws(VaultWriteError) in try coordinated(target, body) }
        }
    }

    /// The file to wait for and to write: a symbolic link is followed, or the replace would put a file in place of the
    /// link and leave the real one as it was. Access is still asked for `url`, the one the user gave.
    private var target: URL {
        let isLink = (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path(percentEncoded: false))) != nil
        return isLink ? url.resolvingSymlinksInPath() : url
    }

    private func coordinated<T>(_ url: URL, _ body: () throws(VaultWriteError) -> T) throws(VaultWriteError) -> T {
        var result: Result<T, VaultWriteError>?
        var error: NSError?
        let coordinator = NSFileCoordinator(filePresenter: presenter)
        guard control?.willWait(with: coordinator) ?? true else { throw .access(Self.stopped) }
        coordinator.coordinate(
            writingItemAt: url, options: Self.writingOptions, error: &error
        ) { url in
            granted = url
            defer { granted = nil }
            result = Result(catching: body)
        }
        guard let result else { throw .access(VaultStorageError(coordination: error)) }
        return try result.get()
    }

    func read() throws(VaultStorageError) -> VaultFileSnapshot {
        try VaultFileSnapshot(coordinated: try grantedURL())
    }

    /// Writes a temporary file and renames it over the vault: on a throw the vault is as it was. The permissions are
    /// kept, a read-only file is replaced; the creation date and the extended attributes (Finder tags) are not kept.
    /// `FileManager.replaceItemAt` keeps them, but may leave the original elsewhere when it fails (LOT-041, part 2).
    func replace(with contents: Data) throws(VaultStorageError) {
        let url = try grantedURL()
        guard control?.beginReplace() ?? true else { throw Self.stopped }
        do {
            try contents.write(to: url, options: .atomic)
        } catch {
            throw VaultStorageError(error)
        }
    }

    /// Deletes a new vault's file that did not land whole (LOT-043).
    func remove() throws(VaultStorageError) {
        let url = try grantedURL()
        guard control?.beginReplace() ?? true else { throw Self.stopped }
        do {
            try FileManager.default.removeItem(at: url)
        } catch {
            throw VaultStorageError(error)
        }
    }

    /// The save was stopped before it replaced the file. The app says "stopped", not this.
    private static let stopped = VaultStorageError.failed("stopped")

    /// Refuses a read or a replace outside the access, which would not be coordinated.
    private func grantedURL() throws(VaultStorageError) -> URL {
        guard let granted else { throw .failed("outside the coordinated access") }
        return granted
    }
}
