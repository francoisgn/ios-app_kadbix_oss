// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit

/// What the first screen lists of an opened database: group names and entry titles, no secret (AGENTS.md §3.8).
struct DatabaseOutline: Identifiable, Equatable, Sendable {
    /// An entry, by its title.
    struct EntryRow: Identifiable, Equatable, Sendable {
        let id: UUID
        let title: String
    }

    let id: UUID
    let name: String
    let entries: [EntryRow]
    let groups: [DatabaseOutline]

    /// The outline of a group of the engine's model, children in document order.
    init(_ group: Group) {
        id = group.uuid
        name = group.name
        entries = group.entries.map { EntryRow(id: $0.uuid, title: $0.field("Title")?.value.text ?? "") }
        groups = group.groups.map(DatabaseOutline.init)
    }
}

/// Why a database did not open, as the user is told it (one message per case).
enum DatabaseOpenError: Error, Equatable, Sendable {
    /// The header MAC does not match: almost always a wrong password (the engine cannot tell it from tampering).
    case wrongPassword
    /// Not a KDBX file (signature or header unreadable).
    case notADatabase
    /// A format, cipher, KDF or inner stream this version does not read yet.
    case unsupported
    /// The KDF asks for more memory than this device gives the app (lesson K1).
    case kdfMemoryAboveLimit
    /// Opening was cancelled.
    case cancelled
    /// The file is damaged after the key was proven, or the platform crypto failed.
    case damaged
    /// The file cannot be read (provider error, permission, not downloaded).
    case unreadable
    /// The password cannot form a key (empty password and no key file).
    case noKey

    init(_ error: KDBXError) {
        switch error {
        case .wrongKeyOrCorrupted: self = .wrongPassword
        case .header: self = .notADatabase
        case .versionNotSupportedYet, .unknownCipher, .innerStream, .kdf(.unknownKDF): self = .unsupported
        case .kdf(.argon2(.memoryAboveCeiling)): self = .kdfMemoryAboveLimit
        case .cancelled, .kdf(.cancelled): self = .cancelled
        default: self = .damaged
        }
    }
}

/// Opens a database file for the app: the engine's `KDBXDatabase.open` with limits chosen for this device.
enum DatabaseOpener {
    /// Share of the device memory the Argon2 matrix may take: 1/4 leaves room for the app, the decrypted payload and
    /// the system (lesson K1; Apple publishes no per-app memory figure, docs/research/PLATFORM.md §memory).
    static let argon2MemoryShare: UInt64 = 4
    /// Largest decompressed payload: 512 MiB, far above any KeePass database with attachments people keep on a phone,
    /// far below what would exhaust memory (GZip bomb).
    static let maximumDecompressedBytes = 512 << 20

    /// Explicit open limits (lesson K1): never the engine's defaults, which are the format's maxima.
    static func options(
        physicalMemory: UInt64 = ProcessInfo.processInfo.physicalMemory,
        shouldCancel: @escaping @Sendable () -> Bool = { Task.isCancelled }
    ) -> KDBXOpenOptions {
        KDBXOpenOptions(
            argon2MemoryCeilingBytes: min(physicalMemory / argon2MemoryShare, Argon2Parameters.maximumMemoryBytes),
            maximumDecompressedBytes: maximumDecompressedBytes,
            maximumXMLDepth: 256,
            shouldCancel: shouldCancel)
    }

    /// Opens `data` with a password-only key and returns its outline.
    static func open(_ data: Data, password: String, options: KDBXOpenOptions) throws(DatabaseOpenError) -> DatabaseOutline {
        let key: CompositeKey
        do {
            key = try CompositeKey(password: password, keyFile: nil)
        } catch {
            throw .noKey
        }
        do {
            return DatabaseOutline(try KDBXDatabase.open(data, key: key, options: options).root)
        } catch {
            throw DatabaseOpenError(error)
        }
    }
}
