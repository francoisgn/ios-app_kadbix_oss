// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit
import Testing
@testable import Kadbix

/// LOT-041 part 3: what the user is told when a save does not land, in English and French.
@Suite("Save messages")
struct SaveMessageTests {
    static let storage: [VaultStorageError] = [.notFound, .noSpace, .notPermitted, .unavailable, .tooLarge, .failed("NSPOSIXErrorDomain 5")]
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
            #expect(try Self.french(SaveMessage.consequence(.write(error), lockedMeanwhile: locked)) != "MISSING")
        }
    }

    @Test("Different situations are not told in the same words")
    func distinct() {
        func key(_ error: VaultWriteError) -> String { SaveMessage.reason(error).key }
        let apart: [VaultWriteError] = [
            .access(.notFound), .access(.noSpace), .access(.notPermitted), .access(.unavailable), .access(.failed("x")),
            .replace(.tooLarge), .currentFileUnreadable(.tooLarge),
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
            SaveMessage.title(.init(problem: .write(error), vault: "Family", lockedMeanwhile: false))
        }
        #expect(try Self.french(title(.backupNotVerified)).contains("n’a pas pu être enregistré"))
        #expect(try Self.french(title(.readBack(.unreadable(.unavailable)))).contains("non confirmé"))
    }

    @Test("Saving again is only suggested where it can work", arguments: errors)
    func whatToDo(error: VaultWriteError) {
        let suggests = SaveMessage.consequence(.write(error), lockedMeanwhile: false).key.contains("save again")
        switch error {
        // After these two read-backs the file may hold bytes that are not the version opened: a conflict (#284).
        case .conflict, .serialization, .readBack(.unreadable), .readBack(.mismatch(previousIntact: false)),
             .access(.notFound), .currentFileUnreadable(.notFound), .replace(.notFound),
             .access(.tooLarge), .currentFileUnreadable(.tooLarge), .replace(.tooLarge):
            #expect(!suggests, "\(error)")
        default:
            #expect(suggests, "\(error)")
        }
        #expect(!SaveMessage.consequence(.write(error), lockedMeanwhile: true).key.contains("save again"))
    }

    @Test("Too large: the limit is named, in both languages; a file that grew elsewhere is told apart from our own changes (#301)")
    func tooLarge() throws {
        let limit = "\(DatabaseOpener.maximumFileBytes >> 20)"
        for error in [VaultWriteError.replace(.tooLarge), .currentFileUnreadable(.tooLarge)] {
            #expect(SaveMessage.reason(error).key.contains(limit + " MiB"), "\(error)")
            #expect(try Self.french(SaveMessage.reason(error)).contains(limit + " Mio"), "\(error)")
        }
        #expect(SaveMessage.reason(.replace(.tooLarge)).key.contains("Your changes"))
        // Only our own changes can be undone by an edit (#319).
        let advice = SaveMessage.consequence(.write(.replace(.tooLarge)), lockedMeanwhile: false)
        #expect(advice.key.contains("make the vault smaller") && advice.key.contains("copy by hand"))
        #expect(try Self.french(advice).contains("allégez le coffre"))
        let elsewhere = SaveMessage.consequence(.write(.currentFileUnreadable(.tooLarge)), lockedMeanwhile: false)
        #expect(elsewhere.key == SaveMessage.copyByHand.key)
        #expect(SaveMessage.reason(.currentFileUnreadable(.tooLarge)).key.contains("Another app or device"))
    }

    @Test("The time that iOS gave ran out: said with the state of the file and what became of the edits, in both languages")
    func timeUp() throws {
        #expect(SaveMessage.reason(.timeUp).key.contains("Nothing was written"))
        #expect(try Self.french(SaveMessage.reason(.timeUp)).contains("Rien n’a été écrit"))
        #expect(SaveMessage.consequence(.timeUp, lockedMeanwhile: false).key.contains("save again"))
        #expect(SaveMessage.consequence(.timeUp, lockedMeanwhile: true).key.contains("no longer in memory"))
    }

    @Test("A conflict starts with what matters most: nothing was overwritten")
    func conflictStart() throws {
        let reason = SaveMessage.reason(.conflict(found: Self.fingerprint))
        #expect(reason.key.hasPrefix("Nothing was overwritten"))
        #expect(try Self.french(reason).hasPrefix("Rien n’a été écrasé"))
    }

    @Test("The list and the lock's question advise Save only where it can work, in both languages")
    func adviceBeforeLock() throws {
        for (changes, saves) in [
            (UnsavedChanges(), true), (UnsavedChanges(canBeSaved: false), false), (UnsavedChanges(nextSaveWouldFail: true), false)
        ] {
            #expect(changes.explanation.key.contains("Tap Save") == saves)
            #expect(try Self.french(changes.explanation) != "MISSING")
        }
        for canWork in [true, false] {
            let text = SaveMessage.beforeLock(saveCanWork: canWork)
            #expect(text.key.contains("then Save") == canWork)
            #expect(text.key.contains("already saved") && text.key.contains("stays in the file"), "Lock does not undo a save")
            #expect(try Self.french(text) != "MISSING")
        }
    }

    static func french(alert problem: UnlockModel.SaveProblem) throws -> [String] {
        [try french(SaveMessage.title(.init(problem: problem, vault: "V", lockedMeanwhile: true))),
         try french(SaveMessage.reason(problem)), try french(SaveMessage.consequence(problem, lockedMeanwhile: true))]
    }

    @Test("Said at a later launch: translated, dated, and a save cut short claims neither that it landed nor that it did not")
    func laterLaunch() throws {
        for problem in [UnlockModel.SaveProblem.interrupted, .leftUnsaved, .unknownCause] {
            #expect(try !Self.french(alert: problem).contains("MISSING"), "\(problem)")
        }
        let cut = UnlockModel.SaveFailure(problem: .interrupted, vault: "V", lockedMeanwhile: true, date: .distantPast)
        #expect(SaveMessage.title(cut).key == "Save of “%@” Not Confirmed")
        let reason = SaveMessage.reason(.interrupted).key
        #expect(reason.contains("does not know") && reason.contains("could not check") && !reason.contains("is whole"))
        #expect(!reason.contains("othing was written"))
        #expect(SaveMessage.consequence(.interrupted, lockedMeanwhile: true).key.contains("look for your last changes"))
        #expect(SaveMessage.text(cut).hasPrefix(Date.distantPast.formatted(date: .long, time: .shortened)))
        // The app was closed: whether the vault locked before is not known.
        for problem in [UnlockModel.SaveProblem.leftUnsaved, .timeUp, .write(.replace(.noSpace))] {
            let later = SaveMessage.consequence(.init(problem: problem, vault: "V", lockedMeanwhile: true, date: .now))
            #expect(later.key.contains("closed since") && !later.key.contains("locked"))
            #expect(try Self.french(later) != "MISSING")
        }
        var now = cut
        now.date = nil
        #expect(SaveMessage.text(now).hasPrefix(String(localized: SaveMessage.reason(.interrupted))))
    }

    @Test("No text says any more that a vault that locks by itself drops the changes without a try")
    func autoLockTexts() throws {
        for text in [UnsavedChanges().explanation, SaveMessage.consequence(.timeUp, lockedMeanwhile: false)] {
            #expect(!text.key.contains("lost") && text.key.contains("tries"), "\(text.key)")
            #expect(text.key.contains("when you leave the app"), "\(text.key)")
            #expect(try Self.french(text) != "MISSING")
        }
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
