// SPDX-License-Identifier: MPL-2.0
import Foundation

// The storage side of the write protocol (ADR 0004 "Write protocol" and "Conflicts"; docs/lots/LOT-041-write-protocol.md).
// The engine sees only these protocols: the app implements `VaultFile` with NSFileCoordinator on a security-scoped URL
// (LOT-041 part 2), tests implement it in memory; `DirectoryBackupStore` implements `VaultBackupStore`. Nothing here
// uses an Apple-only API.

/// Why a storage operation failed, as an adapter reports it: no path, no file content.
public enum VaultStorageError: Error, Equatable, Sendable {
    /// The file or the backup is gone (moved, renamed, deleted, provider removed).
    case notFound
    /// No space left on the device or in the provider's quota.
    case noSpace
    /// The system or the provider refused the operation: read-only location, permission, access no longer granted.
    case notPermitted
    /// The provider could not be reached or did not answer in time (offline, not downloaded, timed out).
    case unavailable
    /// The file, or what would replace it, is above the size the app accepts: it was neither loaded nor written.
    case tooLarge
    /// Any other failure: the error's domain and code only.
    case failed(String)
}

extension VaultStorageError {
    /// Maps an error by its domain (Cocoa, POSIX, a file provider's or the network's), else by its underlying error, else
    /// keeps its domain and code. By domain, not by casting: on Linux `as? CocoaError` succeeds on an error of any domain and would read a
    /// POSIX code as a Cocoa one (EINTR, 4, as `fileNoSuchFile`).
    public init(_ error: any Error) {
        if let storage = error as? VaultStorageError {
            self = storage
            return
        }
        let error = error as NSError
        if error.domain == NSPOSIXErrorDomain, let code = POSIXErrorCode(rawValue: Int32(truncatingIfNeeded: error.code)),
           let mapped = Self.mapped(posix: code) {
            self = mapped
        } else if error.domain == NSCocoaErrorDomain, let mapped = Self.mapped(cocoa: CocoaError.Code(rawValue: error.code)) {
            self = mapped
        } else if let mapped = Self.mapped(providerOrNetwork: error) {
            self = mapped
        } else if let underlying = error.userInfo[NSUnderlyingErrorKey] as? any Error,
                  case let mapped = VaultStorageError(underlying), mapped.isSpecific {
            self = mapped
        } else {
            self = .failed("\(error.domain) \(error.code)")
        }
    }

    private var isSpecific: Bool {
        if case .failed = self { return false }
        return true
    }

    private static func mapped(cocoa code: CocoaError.Code) -> Self? {
        switch code {
        case .fileWriteOutOfSpace: .noSpace
        case .fileNoSuchFile, .fileReadNoSuchFile: .notFound
        case .fileWriteNoPermission, .fileReadNoPermission, .fileWriteVolumeReadOnly: .notPermitted
        // iCloud: the item is not available yet, or the server cannot be reached; the quota is full.
        case .ubiquitousFileUnavailable, .ubiquitousFileUbiquityServerNotAvailable: .unavailable
        case .ubiquitousFileNotUploadedDueToQuota: .noSpace
        default: nil
        }
    }

    /// What third-party providers return (#218). By domain name and number: the engine imports neither FileProvider nor
    /// the network. Sources: NSFileProviderError.h (https://developer.apple.com/documentation/fileprovider/nsfileprovidererror/code)
    /// and NSURLError.h (https://developer.apple.com/documentation/foundation/urlerror/code), iOS 27 SDK.
    private static func mapped(providerOrNetwork error: NSError) -> Self? {
        switch (error.domain, error.code) {
        // notAuthenticated: the user must sign in to the provider again.
        case ("NSFileProviderErrorDomain", -1_000): .notPermitted
        // insufficientQuota.
        case ("NSFileProviderErrorDomain", -1_003): .noSpace
        // serverUnreachable, providerDomainTemporarilyUnavailable.
        case ("NSFileProviderErrorDomain", -1_004), ("NSFileProviderErrorDomain", -2_012): .unavailable
        // noSuchItem, providerNotFound, providerDomainNotFound.
        case ("NSFileProviderErrorDomain", -1_005), ("NSFileProviderErrorDomain", -2_001),
             ("NSFileProviderErrorDomain", -2_013): .notFound
        // timedOut, cannotFindHost, cannotConnectToHost, networkConnectionLost, dnsLookupFailed, notConnectedToInternet.
        case ("NSURLErrorDomain", -1_001), ("NSURLErrorDomain", -1_006 ... -1_003), ("NSURLErrorDomain", -1_009): .unavailable
        // userAuthenticationRequired, noPermissionsToReadFile.
        case ("NSURLErrorDomain", -1_013), ("NSURLErrorDomain", -1_102): .notPermitted
        // fileDoesNotExist.
        case ("NSURLErrorDomain", -1_100): .notFound
        default: nil
        }
    }

    private static func mapped(posix code: POSIXErrorCode) -> Self? {
        switch code {
        case .ENOSPC, .EDQUOT: .noSpace
        case .ENOENT: .notFound
        case .EACCES, .EPERM, .EROFS: .notPermitted
        case .ETIMEDOUT, .ENETDOWN, .ENETUNREACH, .EHOSTUNREACH: .unavailable
        default: nil
        }
    }
}

/// The vault file's bytes and modification date, read in one access.
public struct VaultFileSnapshot: Sendable {
    public var contents: Data
    /// The file's content modification date, when the storage gives one.
    public var modificationDate: Date?

    public init(contents: Data, modificationDate: Date?) {
        self.contents = contents
        self.modificationDate = modificationDate
    }
}

/// A version of the vault file: size, SHA-256 of the bytes, modification date. Recorded when the vault is opened,
/// compared before each save (ADR 0004 "Conflicts"; docs/research/PLATFORM.md §4: "record modification date + content
/// hash"). The bytes decide: a date that moved over the same bytes is not a conflict (docs/DECISIONS.md
/// `storage.conflict_rule`).
public struct VaultFingerprint: Sendable, Equatable {
    public let size: Int
    public let sha256: [UInt8]
    public let modificationDate: Date?

    public init(contents: Data, modificationDate: Date?) {
        size = contents.count
        sha256 = PlatformCrypto.sha256(of: contents)
        self.modificationDate = modificationDate
    }

    public init(_ snapshot: VaultFileSnapshot) {
        self.init(contents: snapshot.contents, modificationDate: snapshot.modificationDate)
    }

    /// The same bytes (size and SHA-256), whatever the dates.
    public func sameContents(as other: VaultFingerprint) -> Bool {
        size == other.size && sha256 == other.sha256
    }
}

/// The user's vault file, wherever it lives. The writer calls `read` and `replace` only inside `withExclusiveAccess`.
public protocol VaultFile {
    /// Runs `body` while no other coordinated reader or writer can touch the file (the app: one coordinated write
    /// with `.forMerging`, ADR 0004). It also serialises two saves of the same vault, the backups' retention
    /// included, those of one process too (a file coordinator alone does not: it exempts coordinators that share a
    /// presenter): every writer of a vault goes through it. A failure to get that access throws `VaultWriteError.access`.
    func withExclusiveAccess<T>(_ body: () throws(VaultWriteError) -> T) throws(VaultWriteError) -> T
    /// The file's current bytes and modification date.
    func read() throws(VaultStorageError) -> VaultFileSnapshot
    /// Replaces the file's bytes, atomically: on a throw the file is as it was (ADR 0004 "replace through file
    /// coordination"; docs/research/PLATFORM.md §4 "write atomically").
    func replace(with contents: Data) throws(VaultStorageError)
}

/// A kept copy of a previous vault file.
public struct VaultBackup: Sendable, Equatable, Identifiable {
    /// The store's name for it.
    public let id: String
    public let created: Date
    /// Its size in bytes.
    public let size: Int

    public init(id: String, created: Date, size: Int) {
        self.id = id
        self.created = created
        self.size = size
    }
}

/// Where the backups of one vault are kept (`DirectoryBackupStore`: a folder of the app's container per vault,
/// docs/DECISIONS.md `storage.backups_in_engine`).
/// Contract: every `add` creates a new backup with an id no other backup of the store has, now or later, and never
/// overwrites or changes an existing one; `contents(of:)` gives the bytes that were added. The writer reads each
/// new backup back before it replaces the vault file.
public protocol VaultBackupStore {
    /// Keeps `contents` as a new backup made at `created`, under a new unique id.
    func add(_ contents: Data, created: Date) throws(VaultStorageError) -> VaultBackup
    /// The backups kept, in any order.
    func list() throws(VaultStorageError) -> [VaultBackup]
    /// A backup's bytes (restore as a new vault, LOT-041 part 3).
    func contents(of backup: VaultBackup) throws(VaultStorageError) -> Data
    func remove(_ backup: VaultBackup) throws(VaultStorageError)
}

/// Which backups to keep. The defaults are the owner's decision `storage.backup_retention` (docs/DECISIONS.md): the
/// last 10, none older than 90 days. The newest backup is always kept, whatever its age.
public struct BackupRetention: Sendable, Equatable {
    /// At least 1.
    public let maximumCount: Int
    /// Seconds; nil keeps backups whatever their age.
    public let maximumAge: TimeInterval?

    /// 90 days, in seconds.
    public static let decidedMaximumAge: TimeInterval = 90 * 86_400

    public init(maximumCount: Int = 10, maximumAge: TimeInterval? = BackupRetention.decidedMaximumAge) {
        self.maximumCount = max(1, maximumCount)
        self.maximumAge = maximumAge
    }

    /// The backups to remove at `now`: beyond the count, newest first, or older than the age, except the newest.
    public func expired(_ backups: [VaultBackup], now: Date) -> [VaultBackup] {
        let newestFirst = backups.sorted { ($0.created, $0.id) > ($1.created, $1.id) }
        return newestFirst.enumerated().compactMap { index, backup in
            guard index > 0 else { return nil }
            let tooOld = maximumAge.map { now.timeIntervalSince(backup.created) > $0 } ?? false
            return index >= maximumCount || tooOld ? backup : nil
        }
    }
}
