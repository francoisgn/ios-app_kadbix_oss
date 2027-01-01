// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit

/// The app's own steps: making the encrypted file, then reading it back.
extension CreateVaultModel {
    /// Reads the key file, then makes, encrypts and verifies the new vault, on a Dispatch queue (it blocks its thread).
    nonisolated static func prepareFile(_ request: Request, _ control: SaveControl) async -> Result<Prepared, Failure> {
        await prepareFile(request, control, settings: { $0 })
    }

    /// The same with other file settings than a new vault's own (tests: a light key derivation).
    nonisolated static func prepareFile(
        _ request: Request, _ control: SaveControl, settings: @escaping @Sendable (KDBXSaveSettings) -> KDBXSaveSettings
    ) async -> Result<Prepared, Failure> {
        var keyFile: KeyFile?
        if let url = request.keyFile {
            switch await UnlockModel.readKeyFile(url) {
            case .success(let read): keyFile = read
            case .failure(let error): return .failure(.keyFile(error))
            }
        }
        return await onQueue { [keyFile] in prepare(request, keyFile: keyFile, control, settings: settings) }
    }

    nonisolated private static func prepare(
        _ request: Request, keyFile: KeyFile?, _ control: SaveControl, settings: (KDBXSaveSettings) -> KDBXSaveSettings
    ) -> Result<Prepared, Failure> {
        // Erased: stopped while the key file was read. Never taken for an empty password.
        guard let password = request.password.take() else { return .failure(.unchecked) }
        let key: CompositeKey
        var database: Database
        do {
            key = try CompositeKey(forNewVault: password, keyFile: keyFile)
            database = try Database(newVaultNamed: request.name, now: KDBXTimestamp(.now))
        } catch {
            // The key always has a component; only the system's random source can fail here.
            return .failure(.engine(.serialization(.backendFailure)))
        }
        database.saveSettings = database.saveSettings.map(settings)
        let options = DatabaseOpener.options(shouldCancel: { control.isStopped })
        do throws(VaultCreateError) {
            let saving = KDBXSaveOptions(
                argon2MemoryCeilingBytes: options.argon2MemoryCeilingBytes, readBack: options, shouldCancel: options.shouldCancel)
            let file = try VaultCreator.prepare(database, key: key, options: saving)
            // Erased: stopped or locked meanwhile.
            guard request.key.hold(key) else { return .failure(.unchecked) }
            return .success(Prepared(file: file, key: request.key))
        } catch {
            return .failure(.engine(error))
        }
    }

    /// Reads the file in its place under file coordination (ADR 0004), and decrypts it.
    nonisolated static func checkFile(
        _ url: URL, _ prepared: Prepared, _ control: SaveControl
    ) async -> Result<OpenedVault, Failure> {
        await checkFile(url, prepared, control, exclusion: .shared)
    }

    /// The same after the saves of another exclusion than the app's (tests: one that does not end).
    nonisolated static func checkFile(
        _ url: URL, _ prepared: Prepared, _ control: SaveControl, exclusion: SaveExclusion
    ) async -> Result<OpenedVault, Failure> {
        await onQueue {
            let file = CoordinatedVaultFile(url: url, presenter: nil, exclusion: exclusion, control: control)
            do throws(VaultCreateError) {
                let landed = try VaultCreator.check(prepared.file, in: file)
                // Only now: nothing waits for a storage service any more. Erased: stopped or locked meanwhile.
                guard let key = prepared.key.take() else { return .failure(.unchecked) }
                let created = try landed.open(key: key, options: DatabaseOpener.options(shouldCancel: { control.isStopped }))
                return .success(OpenedVault(
                    database: created.database,
                    saving: VaultSaveContext(key: key, openOptions: DatabaseOpener.options(), fingerprint: created.fingerprint)))
            } catch {
                return .failure(.engine(error))
            }
        }
    }

    /// Neither the main thread nor Swift's cooperative pool: a storage service can hold the thread.
    nonisolated private static func onQueue<Value: Sendable>(_ work: @escaping @Sendable () -> Value) async -> Value {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async { continuation.resume(returning: work()) }
        }
    }
}
