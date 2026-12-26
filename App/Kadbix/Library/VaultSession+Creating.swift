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
        if refusedForUnsavedChanges() { return }
        // The file took the place of a listed vault's: what the Keychain keeps for that row is the old vault's password.
        if let replaced = vaults.record(of: made.url) { vaults.resetBiometrics(for: replaced.id) }
        choose(made.url, row: nil)
        unlock.setKeyFile(made.keyFile)
        unlock.password = made.password
        unlock.unlock(with: made.vault)
    }

    /// The app locks: the sheet drops what was typed and its key, and a vault just created is not opened.
    func lockCreation() {
        creation?.lock()
        created = nil
    }
}
