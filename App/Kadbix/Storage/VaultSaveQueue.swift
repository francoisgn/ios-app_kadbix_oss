// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit

/// Everything a save needs, taken from the model when it starts: a lock or another vault changes nothing to it.
struct VaultSaveRequest: Sendable {
    let database: Database
    let context: VaultSaveContext
    let url: URL
    let presenter: VaultPresenter?
    /// The row of My Vaults, which names the folder of its backups.
    let vault: VaultRecord.ID
    /// `VaultBackupFolder.root` in the app.
    let backups: URL
    /// The largest file a save writes; a test sets a smaller one.
    var maximumFileBytes = DatabaseOpener.maximumFileBytes
}

/// Where the app's saves run: one serial Dispatch queue of their own. A save blocks its thread (key derivation, file
/// coordination, provider), so never the main thread nor Swift's cooperative pool; one queue keeps them in order, where
/// `SaveExclusion` alone would not, and a save stuck in a provider takes no thread from the opens (review of #277).
enum VaultSaveQueue {
    private static let queue = DispatchQueue(label: "Kadbix.VaultSaveQueue", qos: .userInitiated)

    /// The file as the save left it, or why it did not land.
    static func run(_ request: VaultSaveRequest, _ control: SaveControl) async -> Result<VaultFingerprint, VaultWriteError> {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: write(request, control)) }
        }
    }

    /// Runs `work` once the saves that wait are over: one of them can be writing the very backups it is about.
    static func afterSaves<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: work()) }
        }
    }

    private static func write(_ request: VaultSaveRequest, _ control: SaveControl) -> Result<VaultFingerprint, VaultWriteError> {
        Result { () throws(VaultWriteError) in
            let store: DirectoryBackupStore
            do throws(VaultStorageError) {
                store = try VaultBackupFolder.store(for: request.vault, in: request.backups)
            } catch {
                throw .backup(error)
            }
            var options = request.context.saveOptions
            options.shouldCancel = { control.isStopped }
            let file = CoordinatedVaultFile(url: request.url, presenter: request.presenter, control: control)
            return try VaultWriter(file: file, backups: store, maximumFileBytes: request.maximumFileBytes)
                .save(request.database, key: request.context.key, options: options, expected: request.context.fingerprint).fingerprint
        }
    }
}
