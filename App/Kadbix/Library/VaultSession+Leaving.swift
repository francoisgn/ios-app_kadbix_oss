// SPDX-License-Identifier: MPL-2.0
import Foundation

/// Leaving and locking the open vault (docs/DECISIONS.md ui.vault_back, #253).
extension VaultSession {
    /// The row of the vault that is unlocked now, on screen or left open behind My Vaults; nil when none is. By its id,
    /// else by its file: saving the list can give a row the id of an older saved one (`VaultsModel.merge`).
    var unlockedRow: VaultRecord.ID? {
        guard isOpened else { return nil }
        let records = vaults.library.records
        if let row, records.contains(where: { $0.id == row }) { return row }
        let key = unlock.fileURL?.standardizedFileURL.path(percentEncoded: false)
        return records.first { $0.key == key }?.id
    }

    /// The vault on screen cannot be left: it holds edits its file does not have.
    var blocksLeaving: Bool { unlock.hasUnsavedChanges }

    /// Back was tapped, or its swipe tried, while `blocksLeaving`: says why nothing happens.
    func refuseLeaving() {
        leaveRefused = true
    }

    /// The guard of every route that would replace, lock or walk away from the open vault: with unsaved changes the
    /// vault comes back on screen with the reason, and the caller stops.
    func refusedForUnsavedChanges() -> Bool {
        guard blocksLeaving else { return false }
        if path.isEmpty { path = [.vault] }
        refuseLeaving()
        return true
    }

    /// The stack shows `path` now (`VaultStack` calls this once SwiftUI has handled the change). A vault with unsaved
    /// changes that was popped comes back here, with the reason, not in the pop itself: SwiftUI would then see the same
    /// path as before and stay on My Vaults (review of #275).
    func pathChanged() {
        if path.isEmpty { _ = refusedForUnsavedChanges() }
    }

    /// The file is the one of the vault that is unlocked now. A false "no" only asks for the password again.
    func isUnlockedFile(_ url: URL) -> Bool {
        guard isOpened, let open = unlock.fileURL else { return false }
        return open.standardizedFileURL.path(percentEncoded: false) == url.standardizedFileURL.path(percentEncoded: false)
    }

    /// "Lock", on the vault's screen or on its row: unsaved edits are lost on lock, so it asks first, never silently.
    func requestLock() {
        guard blocksLeaving else { return lockOpenVault() }
        if path.isEmpty { path = [.vault] }
        confirmingLock = true
    }

    /// "Discard Changes and Lock".
    func discardAndLock() {
        lockOpenVault()
    }

    /// "Remove" on a row. The unlocked vault locks with it: without its row nothing would show it is open.
    func remove(_ id: VaultRecord.ID) {
        if id == unlockedRow {
            if refusedForUnsavedChanges() { return }
            lockOpenVault()
        }
        vaults.remove(id)
    }
}
