// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit

/// What an import needs of the open vault (#252).
extension UnlockModel {
    /// Tells whether anything changed in the open vault since: which open it is of, and how many edits it had.
    struct EditState: Equatable, Sendable {
        let open: Int
        let revision: Int
    }

    var editState: EditState { EditState(open: opens, revision: revision) }

    /// Puts the vault back as it was before an import whose save did not land: `database` is what the file holds. False when
    /// that is not known (`fileInDoubt`), or when anything happened since (an edit, a lock, another save): the import then stays
    /// as unsaved changes. The failure is the import's to tell: it leaves no alert behind, and no record for the next launch.
    func undoImport(to database: Database, from state: EditState) -> Bool {
        guard self.database != nil, editState == state, !isSaving, fileInDoubt == nil else { return false }
        commit(database)
        hasUnsavedChanges = false
        nextSaveWouldFail = false
        heardEndings = []
        leavingRow = nil
        unreadFailures.removeAll { $0.open == state.open }
        recordWhatIsUnsaid(of: rowOnScreen?())
        return true
    }
}
