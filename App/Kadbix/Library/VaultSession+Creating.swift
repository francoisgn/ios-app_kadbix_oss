// SPDX-License-Identifier: MPL-2.0
import Foundation

/// Creating a vault from My Vaults (LOT-043, docs/lots/LOT-043-create-vault.md).
extension VaultSession {
    /// "New Vault…": the sheet that creates one.
    func createNew() {
        if refusedForUnsavedChanges() { return }
        generation += 1
        locating = nil
        creation = CreateVaultModel { [weak self] made in
            self?.created = made
            self?.creation = nil
        }
    }

    /// The sheet is gone: the vault it created opens, with no second unlock.
    func creationClosed() {
        guard let made = created else { return }
        created = nil
        generation += 1
        if refusedForUnsavedChanges() { return list(made) }
        forgetReplaced(by: made)
        choose(made.url, row: nil)
        unlock.setKeyFile(made.keyFile)
        unlock.password = made.password
        unlock.unlock(with: made.vault)
    }

    /// The app locks: the sheet drops what was typed and its key, and a vault just created is listed, not opened.
    func lockCreation() {
        creation?.lock()
        guard let made = created else { return }
        created = nil
        list(made)
    }

    /// A row for a created vault that does not open now: its file is there, and its sheet has nothing left to say.
    private func list(_ made: CreateVaultModel.Created) {
        forgetReplaced(by: made)
        guard let row = try? vaults.recordOpened(made.url) else { return }
        vaults.rememberKeyFile(made.keyFile, for: row)
    }

    /// The file may have taken the place of a listed vault's: the Keychain then keeps the old vault's password for its row.
    private func forgetReplaced(by made: CreateVaultModel.Created) {
        if let replaced = vaults.record(of: made.url) { vaults.resetBiometrics(for: replaced.id) }
    }
}
