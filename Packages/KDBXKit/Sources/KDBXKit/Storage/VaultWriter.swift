// SPDX-License-Identifier: MPL-2.0
import Foundation

/// Saves a vault by the write protocol of ADR 0004: serialise, decrypt and verify the new bytes in memory, compare the
/// file with the version that was opened, keep a backup of the previous file, replace it, read it back, and only then
/// report success (docs/lots/LOT-041-write-protocol.md). On every failure before the replace the file is untouched; a
/// failed read-back puts the previous bytes back when it can, and says whether the previous file is intact.
public struct VaultWriter {
    public let file: any VaultFile
    public let backups: any VaultBackupStore
    public let retention: BackupRetention
    /// The largest file the app opens; nil: no limit. A larger one is refused before the file is waited for: it could not
    /// be read back, nor opened again.
    public let maximumFileBytes: Int?
    /// The clock that dates backups and ages them.
    let now: () -> Date

    public init(
        file: any VaultFile, backups: any VaultBackupStore, retention: BackupRetention = .init(), maximumFileBytes: Int? = nil,
        now: @escaping () -> Date = { Date() }
    ) {
        self.file = file
        self.backups = backups
        self.retention = retention
        self.maximumFileBytes = maximumFileBytes
        self.now = now
    }

    /// Writes `database` with `key` over the vault file, which must still be the version `expected` describes (the
    /// fingerprint recorded at open, or the one the previous save returned). `options.readBack` must be the options the
    /// vault was opened with (#40, LOT-013 note), so that what opened also saves.
    /// The new bytes are this call's own: they are gone when it returns, a conflict included. A caller that wants them after a
    /// conflict calls `prepare`, then `write`.
    public func save(
        _ database: Database, key: CompositeKey, options: KDBXSaveOptions, expected: VaultFingerprint
    ) throws(VaultWriteError) -> VaultWriteResult {
        try write(try Self.prepare(database, key: key, options: options), expected: expected)
    }

    /// Steps (a) and (b): serialises and verifies in memory. `KDBXDatabase.save` reads its bytes back (header, HMAC, exact
    /// payload, parse, census) before it returns them. The KDF runs here, before the file is locked, and only here.
    /// The caller owns the bytes, as long as it holds the value returned: nothing else keeps them.
    public static func prepare(
        _ database: Database, key: CompositeKey, options: KDBXSaveOptions
    ) throws(VaultWriteError) -> NewVaultFile {
        do {
            return NewVaultFile(contents: try KDBXDatabase.save(database, key: key, options: options))
        } catch {
            throw .serialization(error)
        }
    }

    /// Steps (c) to (f): puts `prepared` in place of the version `expected` describes, as `save` does. It derives no key and
    /// keeps no reference to the bytes: after a conflict they are still the caller's, to keep (`KeptChangesStore`) or to drop.
    public func write(
        _ prepared: NewVaultFile, expected: VaultFingerprint
    ) throws(VaultWriteError) -> VaultWriteResult {
        let contents = prepared.contents
        if let maximumFileBytes, contents.count > maximumFileBytes { throw .replace(.tooLarge) }
        // The retention runs inside the same access: two saves of one vault never interleave, so one save's retention
        // cannot remove the backup another save is about to return (CodeRabbit on #208).
        return try file.withExclusiveAccess { () throws(VaultWriteError) in
            let (fingerprint, backup) = try replace(with: contents, expected: expected)
            let (expired, failure) = applyRetention(keeping: backup)
            return VaultWriteResult(fingerprint: fingerprint, backup: backup, expiredBackups: expired, retentionFailure: failure)
        }
    }

    /// Steps (c) to (f), inside the exclusive access.
    private func replace(with contents: Data, expected: VaultFingerprint) throws(VaultWriteError) -> (VaultFingerprint, VaultBackup) {
        // (c) ADR 0004 "Conflicts": the file must still hold the bytes that were opened; never overwrite another write.
        let current: VaultFileSnapshot
        do {
            current = try file.read()
        } catch {
            throw .currentFileUnreadable(error)
        }
        let found = VaultFingerprint(current)
        guard found.sameContents(as: expected) else { throw .conflict(found: found) }
        // (d) ADR 0004 "keep a local backup of the previous file".
        let backup = try keepBackup(of: current.contents)
        // (e) ADR 0004 "replace through file coordination": atomic by the `VaultFile` contract.
        do {
            try file.replace(with: contents)
        } catch {
            throw .replace(error)
        }
        // (f) ADR 0004 "read back and verify": the bytes that landed must be the bytes verified in (b); a provider can
        // report success and keep the old file (docs/research/PLATFORM.md §4, Google Drive).
        let landed: VaultFileSnapshot
        do {
            landed = try file.read()
        } catch {
            throw .readBack(.unreadable(error))
        }
        guard landed.contents == contents else {
            throw .readBack(.mismatch(previousIntact: restore(current.contents, over: landed.contents)))
        }
        return (VaultFingerprint(landed), backup)
    }

    /// The backup of `previous`, read back before the replace. A save that failed after its backup leaves the newest
    /// backup holding these same bytes: it is reused (compared byte for byte; one that cannot be read is not reused), so
    /// repeated failures do not push distinct older versions out of the retention. A new backup that does not read
    /// back is removed (best effort) for the same reason.
    private func keepBackup(of previous: Data) throws(VaultWriteError) -> VaultBackup {
        let newest: VaultBackup?
        do {
            newest = try backups.list().max(by: { ($0.created, $0.id) < ($1.created, $1.id) })
        } catch {
            throw .backup(error)
        }
        if let newest, newest.size == previous.count, (try? backups.contents(of: newest)) == previous {
            return newest
        }
        let added: VaultBackup
        do {
            added = try backups.add(previous, created: now())
        } catch {
            throw .backup(error)
        }
        let readBack: Data
        do {
            readBack = try backups.contents(of: added)
        } catch {
            try? backups.remove(added)
            throw .backup(error)
        }
        guard readBack == previous else {
            try? backups.remove(added)
            throw .backupNotVerified
        }
        return added
    }

    /// Puts `previous` back when other bytes than the ones written landed; true when the file then holds `previous`.
    /// The file is still locked: no other coordinated writer can have changed it since (c).
    private func restore(_ previous: Data, over landed: Data) -> Bool {
        if landed == previous { return true }
        do {
            try file.replace(with: previous)
            return try file.read().contents == previous
        } catch {
            return false
        }
    }

    /// Removes the backups the retention expires, never `backup` (the one this save made), still inside the exclusive
    /// access. A failure here does not undo a save that landed: it is reported.
    private func applyRetention(keeping backup: VaultBackup) -> ([VaultBackup], VaultStorageError?) {
        var removed: [VaultBackup] = []
        do {
            for old in retention.expired(try backups.list(), now: now()) where old.id != backup.id {
                try backups.remove(old)
                removed.append(old)
            }
        } catch {
            return (removed, error)
        }
        return (removed, nil)
    }
}

/// A save that landed: the file holds the new bytes, read back.
public struct VaultWriteResult: Sendable, Equatable {
    /// The file as it now stands: the `expected` of the next save.
    public let fingerprint: VaultFingerprint
    /// The backup of the previous file (an existing one when it already held those bytes).
    public let backup: VaultBackup
    /// The backups the retention removed.
    public let expiredBackups: [VaultBackup]
    /// Why the retention stopped, if it did; the save itself landed.
    public let retentionFailure: VaultStorageError?
}

/// Why a save did not land. Up to `replace`, the vault file is untouched.
public enum VaultWriteError: Error, Equatable, Sendable {
    /// (a), (b): the database could not be serialised, or its bytes did not verify in memory (`KDBXSaveError`).
    case serialization(KDBXSaveError)
    /// The exclusive access to the file could not be obtained (part 2: the file coordinator's error).
    case access(VaultStorageError)
    /// (c): the file could not be read to compare it with the version that was opened.
    case currentFileUnreadable(VaultStorageError)
    /// (c): the file is not the version that was opened (`found` is what it is now): nothing was written; merge it
    /// (ADR 0004 "Conflicts", LOT-042).
    case conflict(found: VaultFingerprint)
    /// (d): the backup of the previous file could not be kept (disk full included): nothing was written.
    case backup(VaultStorageError)
    /// (d): the backup kept does not read back as the previous file (it was removed): nothing was written.
    case backupNotVerified
    /// (e): the storage refused the replace (disk full, provider refusing the write): the file is as it was. `.tooLarge`:
    /// the new file is above `VaultWriter.maximumFileBytes`, known after (b), before any access or backup.
    case replace(VaultStorageError)
    /// (f): the replace reported success but the read-back failed; the backup holds the previous file.
    case readBack(VaultReadBackFailure)
}

/// What the read-back after the replace found.
public enum VaultReadBackFailure: Equatable, Sendable {
    /// The file could not be read back: its state is unknown.
    case unreadable(VaultStorageError)
    /// The file holds other bytes than the ones written. `previousIntact`: it holds the previous file again (the write
    /// was dropped, or the previous bytes were put back and read back); false: neither, and only the backup has it.
    case mismatch(previousIntact: Bool)
}
