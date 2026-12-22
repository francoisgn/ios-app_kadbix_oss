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

    /// The alert of `saveFailure` was read.
    func saveFailureShown() {
        if let row = saveFailure?.row { journal?.remove(row) }
        saveFailure = nil
    }

    /// The unlock screen shows `lateSave`.
    func lateSaveShown() {
        guard lateSave == .saved, !isInBackground, let row = rowOnScreen?() else { return }
        journal?.remove(row)
    }

    /// The save of `row` ended and there is nothing more to do; `seen`: the user sees it, in the open vault.
    func recordEnd(_ ending: SaveJournal.Ending?, of row: VaultRecord.ID?, seen: Bool = false) {
        guard let row else { return }
        if let ending, !seen { journal?.update(ending, for: row) } else { journal?.remove(row) }
    }

    /// The app leaves the screen. Suspended, it runs nothing: neither a lock nor a save. If iOS closes it then, the changes
    /// are lost and only this record can tell. A failure that was not read yet keeps its reason.
    func recordLeaving() {
        guard hasUnsavedChanges || hasDraft, !isSaving, let row = rowOnScreen?(), saveFailure?.row != row else { return }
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
