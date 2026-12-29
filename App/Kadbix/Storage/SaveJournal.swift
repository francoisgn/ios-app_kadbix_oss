// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit

/// What the next launch must say of a save when iOS closed the app before the user was told how it ended (#286,
/// docs/lots/LOT-041-write-protocol.md): one small file per row of My Vaults, written before the save starts, removed once
/// its end was shown. It holds the row's identifier, a date and a kind of ending: no name, no key, no content. A record
/// that cannot be written or read never stops a save nor an open.
@MainActor
final class SaveJournal {
    /// How far a save went. Raw values are on disk: never renamed; one that is not known reads as `underway`.
    enum Ending: String, Sendable, CaseIterable {
        /// Started, no end seen.
        case underway
        case saved
        /// The app left the screen with unsaved changes, and no save of them ran.
        case unsaved
        case timeUp, conflict, notFound, noSpace, notPermitted, unavailable, tooLarge, fileTooLarge, failed
        case kdbx31, readOnlyFormat, notVerified
        case noBackup, noSpaceForBackup, backupNotVerified
        case notConfirmed, previousKept, damaged
    }

    struct Record: Equatable, Sendable {
        let row: VaultRecord.ID
        /// Nil when it could not be read.
        var date: Date?
        var ending: Ending
    }

    /// The app's journal, one for all its windows: a save of this process is not one that was cut short.
    static let app = SaveJournal(folder: URL.applicationSupportDirectory.appending(path: "Kadbix/Saves"))

    /// Not `.completeFileProtection`: a save started by the device lock ends while the files of that class are closed, and
    /// its end must still be written. Nothing here is secret.
    static let writingOptions: Data.WritingOptions = [.atomic, .completeFileProtectionUntilFirstUserAuthentication]

    private let folder: URL
    /// The rows with a record of this process.
    private var live: Set<VaultRecord.ID> = []
    /// Rows that were merged into another one, or got an older identifier back: a save that started before still names them.
    private var moved: [VaultRecord.ID: VaultRecord.ID] = [:]
    /// Records of a merged row that found another one in their place, and are still to be said.
    private var displaced: [Record] = []

    init(folder: URL) {
        self.folder = folder
    }

    func write(_ ending: Ending, for row: VaultRecord.ID, at date: Date = .now) {
        let row = current(row)
        live.insert(row)
        // The folder is excluded, not the file: an atomic write makes a new file each time.
        var folder = folder
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try folder.setResourceValues(values)
            try JSONEncoder().encode(Stored(date: date, ending: ending.rawValue)).write(to: file(row), options: Self.writingOptions)
        } catch {
            // The save matters more than its record.
        }
    }

    /// The end of a save, unless its record went meanwhile (the row was removed).
    func update(_ ending: Ending, for row: VaultRecord.ID, at date: Date = .now) {
        if live.contains(current(row)) { write(ending, for: row, at: date) }
    }

    func remove(_ row: VaultRecord.ID) {
        let row = current(row)
        live.remove(row)
        try? FileManager.default.removeItem(at: file(row))
    }

    func ending(of row: VaultRecord.ID) -> Ending? {
        exists(current(row)) ? read(current(row)).ending : nil
    }

    /// The identifier a row has now.
    func current(_ row: VaultRecord.ID) -> VaultRecord.ID {
        var row = row
        while let next = moved[row] { row = next }
        return row
    }

    /// `old` is now `new`: its record goes with it. When both have one, neither is dropped (`takeDisplaced`).
    func move(_ old: VaultRecord.ID, to new: VaultRecord.ID) {
        let (old, new) = (current(old), current(new))
        guard old != new else { return }
        moved[old] = new
        guard exists(old) else { return }
        let wasLive = live.remove(old) != nil
        let keepsNew = live.contains(new) && !wasLive
        if exists(new) {
            let loser = read(keepsNew ? old : new)
            displaced.append(Record(row: new, date: loser.date, ending: loser.ending))
        }
        if !keepsNew {
            try? FileManager.default.removeItem(at: file(new))
            try? FileManager.default.moveItem(at: file(old), to: file(new))
            if wasLive { live.insert(new) }
        }
        try? FileManager.default.removeItem(at: file(old))
    }

    /// The records that lost their place to another one, once.
    func takeDisplaced() -> [Record] {
        defer { displaced = [] }
        return displaced
    }

    /// The records an earlier process left, the latest first.
    func leftovers() -> [Record] {
        rows().subtracting(live).map(read).sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
    }

    /// Removes the records an earlier process left for rows that no longer exist.
    func keep(only known: Set<VaultRecord.ID>) {
        for row in rows().subtracting(live).subtracting(known) { remove(row) }
    }

    private func exists(_ row: VaultRecord.ID) -> Bool {
        FileManager.default.fileExists(atPath: file(row).path(percentEncoded: false))
    }

    private func rows() -> Set<VaultRecord.ID> {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return Set(files.filter { $0.pathExtension == "json" }
            .compactMap { UUID(uuidString: $0.deletingPathExtension().lastPathComponent) })
    }

    /// A file that is there and says nothing readable still says that a save was started.
    private func read(_ row: VaultRecord.ID) -> Record {
        let stored = (try? Data(contentsOf: file(row))).flatMap { try? JSONDecoder().decode(Stored.self, from: $0) }
        return Record(row: row, date: stored?.date, ending: stored?.ending.flatMap(Ending.init(rawValue:)) ?? .underway)
    }

    private func file(_ row: VaultRecord.ID) -> URL { folder.appending(path: "\(row.uuidString).json") }

    /// The persisted form: each field is read alone, so one that does not decode costs only itself.
    private struct Stored: Codable {
        var date: Date?
        var ending: String?

        init(date: Date, ending: String) {
            self.date = date
            self.ending = ending
        }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            date = try? container.decodeIfPresent(Date.self, forKey: .date)
            ending = try? container.decodeIfPresent(String.self, forKey: .ending)
        }
    }
}

// MARK: What is recorded of a failure, and said of it later

extension SaveJournal.Ending {
    init(_ problem: UnlockModel.SaveProblem) {
        switch problem {
        case .write(.currentFileUnreadable(.tooLarge)): self = .fileTooLarge
        case .write(let error): self.init(error)
        case .timeUp: self = .timeUp
        case .interrupted: self = .underway
        case .leftUnsaved: self = .unsaved
        case .unknownCause: self = .failed
        }
    }

    private init(_ error: VaultWriteError) {
        switch error {
        case .access(let error), .currentFileUnreadable(let error), .replace(let error): self.init(error)
        case .serialization(.kdbx3RequiresUpgrade): self = .kdbx31
        case .serialization(.noSettings), .serialization(.versionNotWritable): self = .readOnlyFormat
        case .serialization: self = .notVerified
        case .conflict: self = .conflict
        case .backup(.noSpace): self = .noSpaceForBackup
        case .backup: self = .noBackup
        case .backupNotVerified: self = .backupNotVerified
        case .readBack(.unreadable): self = .notConfirmed
        case .readBack(.mismatch(let previousIntact)): self = previousIntact ? .previousKept : .damaged
        }
    }

    private init(_ error: VaultStorageError) {
        switch error {
        case .notFound: self = .notFound
        case .noSpace: self = .noSpace
        case .notPermitted: self = .notPermitted
        case .unavailable: self = .unavailable
        case .tooLarge: self = .tooLarge
        case .failed: self = .failed
        }
    }

    /// The file may hold neither version, or it is not known which one.
    var leavesDoubt: Bool { self == .notConfirmed || self == .damaged }

    /// The problem that is told in the same words; nil for a save that landed.
    var problem: UnlockModel.SaveProblem? {
        switch self {
        case .saved: nil
        case .underway: .interrupted
        case .unsaved: .leftUnsaved
        case .timeUp: .timeUp
        case .failed: .unknownCause
        default: writeError.map { .write($0) }
        }
    }

    private var writeError: VaultWriteError? {
        switch self {
        case .conflict: .conflict(found: VaultFingerprint(contents: Data(), modificationDate: nil))
        case .notFound: .replace(.notFound)
        case .noSpace: .replace(.noSpace)
        case .notPermitted: .replace(.notPermitted)
        case .unavailable: .replace(.unavailable)
        case .tooLarge: .replace(.tooLarge)
        case .fileTooLarge: .currentFileUnreadable(.tooLarge)
        case .kdbx31: .serialization(.kdbx3RequiresUpgrade)
        case .readOnlyFormat: .serialization(.noSettings)
        case .notVerified: .serialization(.structureMismatch)
        case .noBackup: .backup(.unavailable)
        case .noSpaceForBackup: .backup(.noSpace)
        case .backupNotVerified: .backupNotVerified
        case .notConfirmed: .readBack(.unreadable(.unavailable))
        case .previousKept: .readBack(.mismatch(previousIntact: true))
        case .damaged: .readBack(.mismatch(previousIntact: false))
        case .underway, .saved, .unsaved, .timeUp, .failed: nil
        }
    }
}
