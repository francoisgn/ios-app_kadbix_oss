// SPDX-License-Identifier: MPL-2.0
import Foundation

/// The session's side of a merge (LOT-042, #41).
extension VaultSession {
    func connectMerges() {
        unlock.merging.showConflict = { [weak self] in self?.showConflict() == true }
        unlock.merging.appReturned = { [weak self] in self?.merges.flow?.start() }
        merges.save = { [weak self] merged in await self?.saveTask(merged: merged)?.value ?? .nothingToSave }
        merges.announce = { [weak self] in self?.announce($0) }
    }

    /// Opens the merge screen for a save that met another version of the file. Not over something the user is doing: the alert of the
    /// save says then to finish it and to tap Save.
    private func showConflict() -> Bool {
        guard isOpened, !path.isEmpty, editor == nil, unlock.editing == nil, imports.flow == nil, !isPickingFile,
              places.picker == nil, places.question == nil, merges.open() else { return false }
        leaveRefused = false
        confirmingLock = false
        return true
    }

    /// The file of this row has another key since a merge was saved: what this device remembers of the old one opens it no more. The
    /// password is asked for once, then Face ID or Touch ID is offered again. From the save, not the screen, which a lock closes.
    func keyChanged(_ key: MergedVault.NewKey, of row: VaultRecord.ID) async {
        let keyFile = key.keyFile
        if unlock.isSameRow(openRow?.id, row) {
            unlock.setKeyFile(keyFile)
            unlock.biometryKind = nil
            // The password that opened it, if its row is still waited for (`VaultSession+Recording.swift`), is the old one.
            _ = unlock.takeBiometricCandidate()
        }
        guard let record = vaults.library.records.first(where: { unlock.isSameRow($0.id, row) }) else { return }
        // Forgotten first: one that cannot be remembered must not leave the old one there.
        vaults.forgetKeyFile(for: record.id)
        if record.biometrics == .enabled { vaults.resetBiometrics(for: record.id) }
        if let keyFile { await vaults.rememberKeyFile(keyFile, of: URL(filePath: record.key)) }
    }

    /// "Always Merge Automatically" of the open vault.
    var mergesAutomatically: Bool {
        get { openRow?.mergesAutomatically == true }
        set { if let id = openRow?.id { vaults.setMergesAutomatically(newValue, for: id) } }
    }
}
