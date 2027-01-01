// SPDX-License-Identifier: MPL-2.0
import Foundation

/// Creating a vault from My Vaults (LOT-043, docs/lots/LOT-043-create-vault.md).
extension VaultSession {
    /// "New Vault…": the sheet that creates one.
    func createNew() {
        if refusedForUnsavedChanges() { return }
        generation += 1
        locating = nil
        creation = CreateVaultModel(prepare: prepareNewVault, landed: { [weak self] url in
            // At once, not when it is read back: the old file is gone whatever comes next.
            guard let self else { return }
            // One created there before and not listed yet has lost its file: it must not come back with its key file.
            listed(url)
            if let open = unrecorded, VaultsModel.key(of: open.url) == VaultsModel.key(of: url) { unrecorded = nil }
            vaults.fileReplaced(at: url)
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
        // Until its row is there: a lock can come before it opens, and listing it can fail.
        keepUntilListed(made)
        if refusedForUnsavedChanges() { return listCreated() }
        choose(made.url, row: nil)
        unlock.setKeyFile(made.keyFile)
        unlock.password = made.password
        unlock.unlock(with: made.vault)
    }

    /// The app leaves the screen: nothing typed stays, in the sheet or in a vault that waits for it to be gone.
    func leaveCreation() {
        creation?.leave()
        created?.password = ""
    }

    /// The app locks: the sheet drops what was typed and its key, and a vault just created is listed, not opened.
    func lockCreation() {
        creation?.lock()
        if let made = created { keepUntilListed(made) }
        created = nil
        listCreated()
    }

    /// A created vault that has no row yet: where it is, no secret. Known by its own identity: another one can be created at
    /// the same place before a slow storage service has answered for the first.
    struct Unlisted {
        let id = UUID()
        let url: URL
        let keyFile: URL?
    }

    private func keepUntilListed(_ made: CreateVaultModel.Created) {
        listed(made.url)
        unlisted.append(Unlisted(url: made.url, keyFile: made.keyFile))
    }

    /// The vault at `url` has its row.
    func listed(_ url: URL) {
        let place = VaultsModel.key(of: url)
        unlisted.removeAll { VaultsModel.key(of: $0.url) == place }
    }

    /// Tried again at each lock and each time the app comes back: a storage service can refuse a bookmark while the device is
    /// locked. Off the main actor: a service that does not answer holds neither the lock nor the screen.
    func listCreated() {
        guard !unlisted.isEmpty else { return }
        let earlier = listing
        listing = Task { [weak self] in
            await earlier?.value
            guard let self else { return }
            for vault in unlisted {
                // Not when it got its row, or was taken off the list, while the service was asked.
                await vaults.list(vault.url, keyFile: { vault.keyFile }, if: {
                    guard let index = self.unlisted.firstIndex(where: { $0.id == vault.id }) else { return false }
                    self.unlisted.remove(at: index)
                    return true
                })
            }
        }
    }
}
