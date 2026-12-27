// SPDX-License-Identifier: MPL-2.0
import Foundation

/// Creating a vault from My Vaults (LOT-043, docs/lots/LOT-043-create-vault.md).
extension VaultSession {
    /// "New Vault…": the sheet that creates one.
    func createNew() {
        if refusedForUnsavedChanges() { return }
        generation += 1
        locating = nil
        creation = CreateVaultModel(landed: { [weak self] url in
            // At once, not when it is read back: the old file is gone whatever comes next.
            guard let self, let replaced = vaults.record(of: url) else { return }
            vaults.fileReplaced(replaced.id)
        }, created: { [weak self] made in
            self?.created = made
            self?.creation = nil
        })
    }

    /// The sheet is gone: the vault it created opens, with no second unlock.
    func creationClosed() {
        guard let made = created else { return }
        created = nil
        generation += 1
        if refusedForUnsavedChanges() { return list(made) }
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
        unlisted = Unlisted(url: made.url, keyFile: made.keyFile)
        listCreated()
    }

    /// A created vault that has no row yet: where it is, no secret.
    struct Unlisted {
        let url: URL
        let keyFile: URL?
    }

    /// Tried again each time the app comes back: a storage service can refuse a bookmark while the device is locked.
    func listCreated() {
        guard let vault = unlisted, let row = try? vaults.recordOpened(vault.url) else { return }
        unlisted = nil
        vaults.rememberKeyFile(vault.keyFile, for: row)
    }
}
