// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit
import Testing
@testable import Kadbix

/// LOT-041 part 3: what the user is told when a save does not land, in English and French.
@Suite("Save messages")
struct SaveMessageTests {
    static let storage: [VaultStorageError] = [.notFound, .noSpace, .notPermitted, .unavailable, .failed("NSPOSIXErrorDomain 5")]
    static let fingerprint = VaultFingerprint(contents: Data(), modificationDate: nil)
    /// One of each case a user can meet.
    static let errors: [VaultWriteError] = storage.map { .access($0) } + storage.map { .currentFileUnreadable($0) }
        + storage.map { .backup($0) } + storage.map { .replace($0) }
        + [.serialization(.kdbx3RequiresUpgrade), .serialization(.noSettings),
           .serialization(.versionNotWritable(FormatVersion(major: 4, minor: 2))), .serialization(.structureMismatch),
           .conflict(found: fingerprint), .backupNotVerified, .readBack(.unreadable(.unavailable)),
           .readBack(.mismatch(previousIntact: true)), .readBack(.mismatch(previousIntact: false))]

    static func french(_ resource: LocalizedStringResource) throws -> String {
        let path = try #require(Bundle.main.path(forResource: "fr", ofType: "lproj"))
        return try #require(Bundle(path: path)).localizedString(forKey: resource.key, value: "MISSING", table: nil)
    }

    @Test("Every failure has its message, translated", arguments: errors)
    func translated(error: VaultWriteError) throws {
        let french = try Self.french(SaveMessage.reason(error))
        #expect(french != "MISSING", "\(SaveMessage.reason(error).key)")
        for locked in [false, true] {
            #expect(try Self.french(SaveMessage.consequence(error, lockedMeanwhile: locked)) != "MISSING")
        }
    }

    @Test("Different situations are not told in the same words")
    func distinct() {
        func key(_ error: VaultWriteError) -> String { SaveMessage.reason(error).key }
        let apart: [VaultWriteError] = [
            .access(.notFound), .access(.noSpace), .access(.notPermitted), .access(.unavailable), .access(.failed("x")),
            .backup(.noSpace), .backupNotVerified, .conflict(found: Self.fingerprint), .serialization(.kdbx3RequiresUpgrade),
            .serialization(.noSettings), .serialization(.structureMismatch), .readBack(.unreadable(.unavailable)),
            .readBack(.mismatch(previousIntact: true)), .readBack(.mismatch(previousIntact: false))]
        #expect(Set(apart.map(key)).count == apart.count)
    }

    @Test("Only a read-back that did not find the previous file sends to the backups; the others say the file is whole")
    func whereThePreviousVersionIs() {
        for error in Self.errors {
            let text = SaveMessage.reason(error).key
            switch error {
            case .readBack(.unreadable), .readBack(.mismatch(previousIntact: false)):
                #expect(text.contains("previous version is in this vault's backups"), "\(error)")
                #expect(!text.contains("othing was written"), "\(error)")
            case .readBack(.mismatch(previousIntact: true)):
                #expect(text.contains("previous version"), "\(error)")
                #expect(!text.contains("othing was written"), "\(error)")
            default:
                #expect(text.contains("othing was written") || text.contains("othing was overwritten"), "\(error)")
            }
        }
    }

    @Test("The titles are translated; a save that may have landed is not said to have failed")
    func titles() throws {
        func title(_ error: VaultWriteError) -> LocalizedStringResource {
            SaveMessage.title(.init(error: error, vault: "Family", lockedMeanwhile: false))
        }
        #expect(try Self.french(title(.backupNotVerified)).contains("n’a pas pu être enregistré"))
        #expect(try Self.french(title(.readBack(.unreadable(.unavailable)))).contains("non confirmé"))
    }

    @Test("Saving again is only suggested where it can work", arguments: errors)
    func whatToDo(error: VaultWriteError) {
        let suggests = SaveMessage.consequence(error, lockedMeanwhile: false).key.contains("save again")
        switch error {
        case .conflict, .serialization(.kdbx3RequiresUpgrade), .serialization(.noSettings), .serialization(.versionNotWritable),
             .access(.notFound), .currentFileUnreadable(.notFound), .replace(.notFound):
            #expect(!suggests, "\(error)")
        default:
            #expect(suggests, "\(error)")
        }
        #expect(!SaveMessage.consequence(error, lockedMeanwhile: true).key.contains("save again"))
    }

    @Test("Text that said this version cannot save is gone, in both languages")
    func noStaleText() throws {
        for (key, entry) in try LocalizationTests.load().strings {
            let french = entry.localizations?["fr"]?.stringUnit?.value ?? ""
            #expect(!key.contains("This version cannot save"), "\(key)")
            #expect(!french.contains("ne peut pas encore enregistrer") && !french.contains("ne peut pas encore les enregistrer"), "\(key)")
        }
    }
}
