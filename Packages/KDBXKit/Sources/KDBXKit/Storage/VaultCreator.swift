// SPDX-License-Identifier: MPL-2.0
import Foundation

/// Creates a vault file (LOT-043, docs/lots/LOT-043-create-vault.md). `VaultWriter` cannot: it compares with a previous
/// file and backs it up, and a new vault has none. Here the file is serialised and verified in memory (`prepare`), put in
/// place by the caller (the app: the system's own dialog, the only one to ask before it replaces a file), then read back,
/// compared (`check`) and decrypted (`LandedVaultFile.open`). Only then is it created (ADR 0004 "read back and verify → only
/// then report success").
public enum VaultCreator {
    /// The file of a new vault, encrypted with `key`, read back in memory before it is returned (`KDBXDatabase.save`).
    /// Runs the key derivation.
    public static func prepare(
        _ database: Database, key: CompositeKey, options: KDBXSaveOptions
    ) throws(VaultCreateError) -> NewVaultFile {
        do {
            return NewVaultFile(contents: try KDBXDatabase.save(database, key: key, options: options))
        } catch {
            throw .serialization(error)
        }
    }

    /// Reads the file that landed, inside the exclusive access, and gives it once its bytes are those of `new`. It takes no
    /// key: the storage can hold this for as long as it likes, and the caller must not keep the key meanwhile. A file that
    /// starts as ours, random seed included, and does not go on as ours (cut short, garbled) is removed: it would pass for a
    /// vault. Any other content is somebody else's: not touched.
    public static func check(
        _ new: NewVaultFile, in file: any RemovableVaultFile
    ) throws(VaultCreateError) -> LandedVaultFile {
        let landing: Landing
        do {
            landing = try file.withExclusiveAccess { () throws(VaultWriteError) in Self.landing(of: new, in: file) }
        } catch .access(let error) {
            throw .notConfirmed(error)
        } catch {
            // Unreachable: the body throws nothing, and the access only `.access`.
            throw .notConfirmed(.failed("access"))
        }
        switch landing {
        case .whole(let read): return LandedVaultFile(snapshot: read)
        case .incomplete(let removed): throw .incomplete(removed: removed)
        case .other: throw .otherContents
        case .unreadable(let error): throw .notConfirmed(error)
        }
    }

    private enum Landing {
        case whole(VaultFileSnapshot)
        case incomplete(removed: Bool)
        case other
        case unreadable(VaultStorageError)
    }

    private static func landing(of new: NewVaultFile, in file: any RemovableVaultFile) -> Landing {
        let snapshot: VaultFileSnapshot
        do {
            snapshot = try file.read()
        } catch {
            return .unreadable(error)
        }
        if snapshot.contents == new.contents { return .whole(snapshot) }
        guard new.isStart(of: snapshot.contents) else { return .other }
        // Too short to be told from anybody's: nothing, or what every KDBX file starts with. Said, never deleted.
        guard new.isIdentified(in: snapshot.contents) else { return .incomplete(removed: false) }
        do {
            try file.remove()
            return .incomplete(removed: true)
        } catch {
            return .incomplete(removed: false)
        }
    }
}

/// A vault file that can be deleted again: a new one that did not land whole.
public protocol RemovableVaultFile: VaultFile {
    /// Deletes the file; called only inside `withExclusiveAccess`.
    func remove() throws(VaultStorageError)
}

/// The encrypted, verified bytes of a vault that is not in place yet: a new one, or the next version of one (`VaultWriter.prepare`).
/// Only `prepare` makes one, so it never holds clear text.
public struct NewVaultFile: Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public let contents: Data

    /// Whether `landed` holds this file's random seed, which no other file has: before it, every vault starts alike.
    func isIdentified(in landed: Data) -> Bool {
        guard let seed = (try? OuterHeader(bytes: Array(contents)))?.masterSeed else { return false }
        return landed.range(of: Data(seed)) != nil
    }

    /// Whether `landed` is a part of this file, or starts with its header.
    func isStart(of landed: Data) -> Bool {
        if contents.starts(with: landed) { return true }
        guard let header = try? OuterHeader(bytes: Array(contents)) else { return false }
        return landed.starts(with: contents.prefix(header.byteRange.upperBound))
    }

    public var description: String { "NewVaultFile(\(contents.count) bytes)" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: ["bytes": contents.count], displayStyle: .struct) }
}

/// A new vault's file, read back whole from its place: only `VaultCreator.check` makes one.
public struct LandedVaultFile: Sendable {
    fileprivate let snapshot: VaultFileSnapshot

    /// The database, once `key` opens the bytes. Runs the key derivation again, and waits for no storage.
    public func open(key: CompositeKey, options: KDBXOpenOptions) throws(VaultCreateError) -> CreatedVault {
        do {
            let database = try KDBXDatabase.open(snapshot.contents, key: key, options: options)
            return CreatedVault(database: database, fingerprint: VaultFingerprint(snapshot))
        } catch {
            throw .doesNotOpen(error)
        }
    }
}

/// A vault that was created: what its file holds, decrypted, and the file as the first save must find it.
public struct CreatedVault: Sendable {
    public let database: Database
    public let fingerprint: VaultFingerprint
}

/// Why a vault was not created, or not confirmed.
public enum VaultCreateError: Error, Equatable, Sendable {
    /// The new file could not be made, or did not verify in memory: no file exists.
    case serialization(KDBXSaveError)
    /// The file could not be read back: it may be whole, or not there at all. Nothing was deleted.
    case notConfirmed(VaultStorageError)
    /// Only a part of the file landed; `removed`: that part was deleted. False: the storage refused, or the part is too short
    /// to be known as ours.
    case incomplete(removed: Bool)
    /// The place holds another content, not touched: the file is not there.
    case otherContents
    /// The bytes landed, but the credentials do not open them. Not touched.
    case doesNotOpen(KDBXError)
}
