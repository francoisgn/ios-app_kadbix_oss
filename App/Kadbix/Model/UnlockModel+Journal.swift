// SPDX-License-Identifier: MPL-2.0
import Foundation

/// An editor whose changes are not in the vault until Done. A lock drops them (#254).
@MainActor
protocol UnfinishedEdit: AnyObject {
    /// It holds changes the user did not confirm.
    var confirmsCancel: Bool { get }
    var unlock: UnlockModel { get }
}

extension UnfinishedEdit {
    /// The editor closed, by Done or by Cancel: a lock has nothing of it to drop.
    func closed() {
        if unlock.editing === self { unlock.editing = nil }
    }
}

/// What must still be said when iOS closes the app before the user reads it (`SaveJournal`, #286).
extension UnlockModel {
    /// An editor holds changes the user did not confirm.
    var hasDraft: Bool { editing?.confirmsCancel == true }

    /// The failure to say now: the oldest one that nobody has read. Not while a save of the same edits runs: they may land. Nor
    /// while an import is on screen that tells it: the alert would take its sheet away (#252).
    var unread: UnreadFailure? {
        unreadFailures.first { failure in
            !saves.contains { $0.open == failure.open } && (toldByImport == nil || failure.open != toldByImport)
        }
    }

    var saveFailure: SaveFailure? { unread?.failure }

    /// The alert of this failure was read. By its identifier: another one may have come while it was up.
    func saveFailureRead(_ id: UUID) {
        guard let index = unreadFailures.firstIndex(where: { $0.id == id }) else { return }
        let read = unreadFailures.remove(at: index)
        if read.open == opens, database != nil { heardEndings.insert(SaveJournal.Ending(read.failure.problem)) }
        recordWhatIsUnsaid(of: read.failure.row)
    }

    /// The vault locks: the edits of its unread failure are gone, and its own name is no longer used.
    func editsAreGone(from url: URL) {
        for index in unreadFailures.indices where unreadFailures[index].open == opens && !unreadFailures[index].failure.lockedMeanwhile {
            unreadFailures[index].failure.lockedMeanwhile = true
            unreadFailures[index].failure.vault = Self.fileName(url)
        }
    }

    /// What an earlier launch, or a row that was merged into this one, left to say of a vault.
    func tell(_ left: SaveJournal.Record, of vault: String) {
        guard let problem = left.ending.problem else { return }
        let failure = SaveFailure(problem: problem, vault: vault, row: left.row, lockedMeanwhile: true, date: left.date)
        unreadFailures.append(UnreadFailure(id: UUID(), open: nil, date: left.date ?? .distantPast, failure: failure))
    }

    /// Whether two identifiers are of one row: the saved list can give a row an older identifier back (`VaultsModel.merge`).
    func isSameRow(_ one: VaultRecord.ID?, _ other: VaultRecord.ID?) -> Bool {
        guard let one, let other else { return false }
        return one == other || journal.map { $0.current(one) == $0.current(other) } == true
    }

    /// The unlock screen shows `lateSave`.
    func lateSaveShown() {
        guard lateSave == .saved, !isInBackground, let row = rowOnScreen?() else { return }
        journal?.remove(row)
    }

    /// The vault opens: what a save wrote is on screen. "Your changes were saved." said later would be read as the end of other
    /// changes, discarded since (review round 2 of #287).
    func forgetLanding() {
        if let row = rowOnScreen?(), journal?.ending(of: row) == .saved { journal?.remove(row) }
    }

    /// The record of `row` once a save ended without a failure, or a failure was read: the last failure that nobody has read
    /// yet, else `otherwise`, else none. While a save of it runs, the record is that save's.
    func recordWhatIsUnsaid(of row: VaultRecord.ID?, otherwise: SaveJournal.Ending? = nil) {
        guard let row, let journal, !saves.contains(where: { isSameRow($0.vault, row) }) else { return }
        if let left = unreadFailures.last(where: { isSameRow($0.failure.row, row) }) {
            journal.update(SaveJournal.Ending(left.failure.problem), for: row, at: left.date)
        } else if let otherwise {
            journal.update(otherwise, for: row)
        } else {
            journal.remove(row)
        }
    }

    /// The app leaves the screen. Suspended, it runs nothing: neither a lock nor a save. If iOS closes it then, the changes
    /// are lost and only this record can tell. A failure that was not read yet keeps its reason.
    func recordLeaving() {
        guard hasUnsavedChanges || hasDraft, !isSaving, let row = rowOnScreen?(),
              !unreadFailures.contains(where: { isSameRow($0.failure.row, row) }) else { return }
        journal?.write(fileInDoubt ?? .unsaved, for: row)
        leavingRow = row
    }

    /// The app is back, and locked first if it had to: the changes are here, or their own save has its record.
    func recordReturn() {
        if let row = leavingRow { journal?.remove(row) }
        leavingRow = nil
        guard let row = rowOnScreen?(), journal?.ending(of: row) == .saved else { return }
        if database != nil { journal?.remove(row) } else if lateSave == nil { lateSave = .saved }
    }
}
