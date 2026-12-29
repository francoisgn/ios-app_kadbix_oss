// SPDX-License-Identifier: MPL-2.0
import Foundation

/// Leaving and locking the open vault (docs/DECISIONS.md ui.vault_back, #253).
extension VaultSession {
    enum Route: Hashable {
        case vault
        /// An entry of the open vault (LOT-025).
        case entry(UUID)
    }

    /// Whether a vault is unlocked.
    var isOpened: Bool {
        if case .opened = unlock.phase { return true }
        return false
    }

    /// Whether a vault is open, opening or being created: a key is in memory (the app keeps a short
    /// background task then, to hear the device lock).
    var hasOpenVault: Bool {
        if creation?.isBusy == true || created != nil { return true }
        switch unlock.phase {
        case .opened, .opening: return true
        case .noFile, .locked, .failed: return false
        }
    }

    /// What's New and Languages wait (`LaunchWindows`): something is to be said of a save, or the user is opening or creating
    /// a vault, or has one open. Left unlocked behind My Vaults too (docs/DECISIONS.md ui.vault_back): its row's Lock stays in
    /// reach.
    var holdsLaunchWindows: Bool {
        unlock.unread != nil || isImporting || opening > 0 || !path.isEmpty || isOpened || creation != nil || created != nil
            || window.removal != nil || window.elsewhere != nil
    }

    /// The device locked (protected data about to become unavailable): the vault locks at once.
    func deviceLocked() {
        lockByItself()
    }

    /// Whether Face ID / Touch ID can reopen the vault on screen: its password is stored behind biometrics and the
    /// device offers biometry now. It may answer yes when the reopen will in fact need the password (biometrics
    /// re-enrolled, which invalidates the Keychain item; the key file's bookmark lost): on purpose, as that only yields
    /// the shorter delay, never a longer one.
    /// Not only for an open vault (`isOpened`): the app can leave while it still opens, and the vault would then be open for
    /// 60 s instead of 30 s.
    var canReopenWithBiometrics: Bool {
        guard let record = openRow else { return false }
        return record.biometrics == .enabled && vaults.biometricStore.availableKind() != nil
    }

    /// The row of the vault that is unlocked now, on screen or left open behind My Vaults; nil when none is.
    var unlockedRow: VaultRecord.ID? { isOpened ? openRow?.id : nil }

    /// "Unlock with Face ID next time?", asked once after a vault first opens with a password (LOT-023 part 3).
    struct BiometricOffer: Equatable {
        let row: VaultRecord.ID
        let kind: BiometryKind
    }

    /// Why the vault cannot be left, for the alert (`SaveMessage.leaveRefused`).
    enum LeaveRefusal: Sendable {
        /// It has changes that a save can take.
        case unsaved
        /// A save of them is under way.
        case saving
        /// It has changes, and saving cannot work now (`UnlockModel.saveCanWork`).
        case cannotSave
    }

    /// The vault on screen cannot be left: it holds edits its file does not have.
    var blocksLeaving: Bool { unlock.hasUnsavedChanges }

    /// Back was tapped, or its swipe tried, while `blocksLeaving`: says why nothing happens.
    func refuseLeaving() {
        // Taken now: the save may end while the alert is up, and its text does not change under the user's eyes.
        leaveRefusal = unlock.isSaving ? .saving : unlock.saveCanWork ? .unsaved : .cannotSave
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

    /// The file is the one of the vault that is unlocked now. A false "no" only asks for the password again.
    func isUnlockedFile(_ url: URL) -> Bool {
        guard isOpened, let open = unlock.fileURL else { return false }
        return open.standardizedFileURL.path(percentEncoded: false) == url.standardizedFileURL.path(percentEncoded: false)
    }

    /// "Lock", on the vault's screen or on its row: unsaved edits are lost on lock, so it asks first, never silently.
    func requestLock() {
        guard blocksLeaving else { return lockOpenVault() }
        // "Discard" would not be true during a save: Lock is off in the vault then, and refused from anywhere else.
        if unlock.isSaving {
            _ = refusedForUnsavedChanges()
            return
        }
        if path.isEmpty { path = [.vault] }
        confirmingLock = true
    }

    /// "Discard Changes and Lock".
    func discardAndLock() {
        lockOpenVault()
    }

    /// "Remove" on a row: at once, or after the question about its backups. Unsaved changes are said before it.
    func askToRemove(_ id: VaultRecord.ID) {
        if id == unlockedRow, refusedForUnsavedChanges() { return }
        if refusedForOtherWindow(row: id, file: nil) { return }
        window.removal = vaults.removalQuestion(id)
        if window.removal == nil { remove(id) }
    }

    /// The row goes. The unlocked vault locks with it: without its row nothing would show it is open.
    func remove(_ id: VaultRecord.ID) {
        // Again: another window may have opened it while the question was up.
        if refusedForOtherWindow(row: id, file: nil) { return }
        if id == unlockedRow {
            if refusedForUnsavedChanges() { return }
            lockOpenVault()
        }
        // A created vault still waiting for its row can have one since, from a save: it must not come back.
        unlisted.removeAll { vaults.record(of: $0.url)?.id == id }
        vaults.remove(id)
    }
}
