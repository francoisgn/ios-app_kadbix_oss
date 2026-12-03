// SPDX-License-Identifier: MPL-2.0
import Foundation
import Observation

/// The app's navigation between "My Vaults" and a vault (docs/DECISIONS.md ui.home), kept out of the views so it is
/// tested: which row an open updates (reopen, "Locate…"), the picker, and locking when the user leaves a vault.
@MainActor
@Observable
final class VaultSession {
    enum Route: Hashable { case vault }

    let vaults: VaultsModel
    let unlock: UnlockModel
    var path: [Route] = [] {
        didSet { if path.isEmpty { leave() } }
    }
    var isImporting = false
    /// The row the vault being opened belongs to (nil: a new file); set when the open starts, used when it succeeds.
    private(set) var row: VaultRecord.ID?
    /// The row "Locate…" is for, while the picker is up; every other action clears it, so a cancelled picker is inert.
    private var locating: VaultRecord.ID?

    init(vaults: VaultsModel, unlock: UnlockModel) {
        self.vaults = vaults
        self.unlock = unlock
    }

    /// "Open Vault": pick a new file.
    func openNew() {
        locating = nil
        isImporting = true
    }

    /// "Locate…": pick the file a row should now point to.
    func locate(_ record: VaultRecord) {
        locating = record.id
        isImporting = true
    }

    /// The picker returned a file.
    func picked(_ url: URL) {
        row = locating
        locating = nil
        unlock.choose(url)
        path = [.vault]
    }

    /// A row was tapped: reopen it from its bookmark, or locate it when the bookmark no longer resolves.
    func open(_ record: VaultRecord) async {
        locating = nil
        guard let url = await vaults.url(for: record) else {
            locate(record)
            return
        }
        row = record.id
        unlock.choose(url)
        path = [.vault]
    }

    /// Call when the unlock phase changes: a vault that opened joins or updates its row.
    func unlockChanged() {
        guard case .opened = unlock.phase, let url = unlock.fileURL else { return }
        row = try? vaults.recordOpened(url, row: row)
    }

    /// Leaving a vault locks it: the unlocked state must not outlive its screen.
    private func leave() {
        unlock.lock()
        row = nil
    }
}
