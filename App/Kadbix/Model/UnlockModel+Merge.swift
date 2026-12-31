// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit
import Observation

/// What the open vault keeps for its merges (LOT-042, #41).
@MainActor
@Observable
final class MergeState {
    /// What the last merge brought, until the user has read it. Kept over a lock: a vault that locks by itself can be merged after
    /// that. Shown through `UnlockModel.shownMergeReport`.
    fileprivate(set) var report: MergeReport?
    /// The last save found another version of the file, and none has landed since: a lock would lose the changes (#41).
    var hasConflict = false
    /// Shows a conflict in the merge screen, from the session; false: not now, an alert says it.
    @ObservationIgnored var showConflict: @MainActor () -> Bool = { false }
    /// The app is on screen again, for a merge that waits for it; from the session.
    @ObservationIgnored var appReturned: @MainActor () -> Void = {}
    /// Reads the file again. Tests play it.
    @ObservationIgnored var reread: UnlockModel.Reread = UnlockModel.reread

    func say(_ report: MergeReport, of row: VaultRecord.ID?) {
        self.report = report
        self.report?.row = row
    }

    /// The report was read.
    func reportRead() { report = nil }
}

extension UnlockModel {
    /// The file holds this merge, read back: now, and not before, it is the open vault.
    func take(_ merged: MergedVault) {
        commit(merged.database)
        saving = merged.context
    }

    /// The report to show in the vault on screen; nil: none, or it is about another vault.
    var shownMergeReport: MergeReport? {
        guard let report = merging.report, isSameRow(report.row, rowOnScreen?()) else { return nil }
        return report
    }

    /// Whether the merge screen tells how a save ended, and no alert has to: its own save, or the conflict that it opens for. Not
    /// when an earlier failure is still to be read: its alert comes first.
    func isShownByMerge(_ ending: SaveJournal.Ending, _ save: RunningSave, isUnread: Bool) -> Bool {
        save.isMerge || (ending == .conflict && !isUnread && merging.showConflict())
    }
}
