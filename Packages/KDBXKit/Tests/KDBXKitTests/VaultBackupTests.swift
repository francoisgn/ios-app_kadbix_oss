// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import KDBXKit

/// Backups of the previous file (ADR 0004 "keep a local backup of the previous file"): which ones a retention policy
/// expires; and how the Foundation errors of an adapter map to storage errors.
struct VaultBackupTests {
    static func backup(_ seconds: TimeInterval, id: String? = nil) -> VaultBackup {
        VaultBackup(id: id ?? "b\(Int(seconds))", created: Date(timeIntervalSince1970: seconds), size: 1)
    }

    @Test("storage.backup_retention: by default the last 10, none older than 90 days, the newest always kept")
    func decidedDefault() {
        let retention = BackupRetention()
        #expect(retention == BackupRetention(maximumCount: 10, maximumAge: 90 * 86_400))
        let day = 86_400.0, now = Date(timeIntervalSince1970: 200 * day)
        let recent = (0..<12).map { Self.backup(200 * day - Double($0) * 60, id: "r\($0)") }
        #expect(Set(retention.expired(recent, now: now).map(\.id)) == ["r10", "r11"])
        let aged = [Self.backup(200 * day - 89 * day, id: "89d"), Self.backup(200 * day - 91 * day, id: "91d")]
        #expect(retention.expired(aged, now: now).map(\.id) == ["91d"])
        #expect(retention.expired([Self.backup(0, id: "only")], now: now).isEmpty)
    }

    @Test("Retention by count: the newest kept, the rest expired, whatever the listing order")
    func byCount() {
        let backups = [5, 1, 4, 2, 3].map { Self.backup(Double($0)) }
        let expired = BackupRetention(maximumCount: 3).expired(backups, now: Date(timeIntervalSince1970: 10))
        #expect(Set(expired.map(\.id)) == ["b1", "b2"])
    }

    @Test("Retention by age: older than the limit expired, the newest kept even when too old; a count below 1 keeps 1")
    func byAge() {
        let backups = [100, 200, 300].map { Self.backup(Double($0)) }
        let now = Date(timeIntervalSince1970: 1_000)
        #expect(Set(BackupRetention(maximumCount: 10, maximumAge: 750).expired(backups, now: now).map(\.id)) == ["b100", "b200"])
        #expect(Set(BackupRetention(maximumCount: 10, maximumAge: 1).expired(backups, now: now).map(\.id)) == ["b100", "b200"])
        #expect(BackupRetention(maximumCount: 0).maximumCount == 1)
        #expect(BackupRetention(maximumCount: 0).expired(backups, now: now).count == 2)
        #expect(BackupRetention(maximumCount: 3).expired([], now: now).isEmpty)
    }

    @Test("Foundation errors map to storage errors; anything else keeps its domain and code only")
    func errorMapping() {
        #expect(VaultStorageError(CocoaError(.fileWriteOutOfSpace)) == .noSpace)
        #expect(VaultStorageError(CocoaError(.fileNoSuchFile)) == .notFound)
        #expect(VaultStorageError(CocoaError(.fileReadNoSuchFile)) == .notFound)
        #expect(VaultStorageError(CocoaError(.fileWriteNoPermission)) == .notPermitted)
        #expect(VaultStorageError(CocoaError(.fileReadNoPermission)) == .notPermitted)
        #expect(VaultStorageError(CocoaError(.fileWriteVolumeReadOnly)) == .notPermitted)
        #expect(VaultStorageError(POSIXError(.ENOSPC)) == .noSpace)
        #expect(VaultStorageError(POSIXError(.EDQUOT)) == .noSpace)
        #expect(VaultStorageError(POSIXError(.ENOENT)) == .notFound)
        #expect(VaultStorageError(POSIXError(.EACCES)) == .notPermitted)
        #expect(VaultStorageError(POSIXError(.EROFS)) == .notPermitted)
        #expect(VaultStorageError(CocoaError(.fileWriteUnknown)) == .failed("NSCocoaErrorDomain 512"))
        #expect(VaultStorageError(VaultStorageError.unavailable) == .unavailable)
    }

    @Test("Unreachable: network POSIX codes and the iCloud (ubiquity) Cocoa codes; an iCloud quota is no space")
    func unavailableMapping() {
        for code in [ETIMEDOUT, ENETDOWN, ENETUNREACH, EHOSTUNREACH] {
            #expect(VaultStorageError(NSError(domain: NSPOSIXErrorDomain, code: Int(code))) == .unavailable, "\(code)")
        }
        #expect(VaultStorageError(POSIXError(.ETIMEDOUT)) == .unavailable)
        // NSUbiquitousFileUnavailableError 4353, NSUbiquitousFileUbiquityServerNotAvailable 4355,
        // NSUbiquitousFileNotUploadedDueToQuotaError 4354 (Foundation, FoundationErrors.h).
        #expect(VaultStorageError(NSError(domain: NSCocoaErrorDomain, code: 4_353)) == .unavailable)
        #expect(VaultStorageError(NSError(domain: NSCocoaErrorDomain, code: 4_355)) == .unavailable)
        #expect(VaultStorageError(NSError(domain: NSCocoaErrorDomain, code: 4_354)) == .noSpace)
        // The same numbers in another domain mean nothing.
        #expect(VaultStorageError(NSError(domain: "Other", code: Int(ETIMEDOUT))) == .failed("Other \(ETIMEDOUT)"))
    }

    @Test("A plain NSError: mapped by its POSIX or Cocoa domain, else by its underlying error, else domain and code")
    func nsErrorMapping() {
        #expect(VaultStorageError(NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))) == .noSpace)
        #expect(VaultStorageError(NSError(domain: NSPOSIXErrorDomain, code: Int(EROFS))) == .notPermitted)
        #expect(VaultStorageError(NSError(domain: NSCocoaErrorDomain, code: CocoaError.fileWriteOutOfSpace.rawValue)) == .noSpace)
        // A provider's own domain says nothing; what it wraps does.
        let wrapping = NSError(domain: "ProviderDomain", code: 7, userInfo: [NSUnderlyingErrorKey: POSIXError(.ENOSPC)])
        #expect(VaultStorageError(wrapping) == .noSpace)
        let nested = NSError(domain: "Outer", code: 1, userInfo: [NSUnderlyingErrorKey: wrapping])
        #expect(VaultStorageError(nested) == .noSpace)
        let opaque = NSError(domain: "ProviderDomain", code: 7, userInfo: [NSUnderlyingErrorKey: NSError(domain: "Inner", code: 3)])
        #expect(VaultStorageError(opaque) == .failed("ProviderDomain 7"))
        #expect(VaultStorageError(NSError(domain: NSPOSIXErrorDomain, code: Int(EINTR))) == .failed("\(NSPOSIXErrorDomain) \(EINTR)"))
    }
}
