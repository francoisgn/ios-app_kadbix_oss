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
