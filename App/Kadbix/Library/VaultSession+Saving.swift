// SPDX-License-Identifier: MPL-2.0
import Foundation

/// Saving the open vault (docs/DECISIONS.md ui.save_button, docs/lots/LOT-041-write-protocol.md part 3).
extension VaultSession {
    /// The session of the app itself.
    static func app() -> VaultSession {
        VaultSession(vaults: VaultsModel(), unlock: UnlockModel(), journal: .app)
    }

    /// A save that an earlier launch started, and whose end the user was never told (#286): said when the app is on screen,
    /// one vault at a time. One that landed is no alert: its unlock screen says it (`UnlockModel.lateSave`).
    func tellSaveCutShort() {
        // While the list is not known, a record cannot be given its vault's name: kept for the next launch.
        guard unlock.saveFailure == nil, vaults.canSave, let journal = unlock.journal else { return }
        let records = vaults.library.records
        journal.keep(only: Set(records.map(\.id)))
        for left in journal.leftovers() {
            guard let problem = left.ending.problem,
                  let record = records.first(where: { $0.id == left.row }) else { continue }
            unlock.saveFailure = UnlockModel.SaveFailure(
                problem: problem, vault: UnlockModel.fileName(URL(filePath: record.name)), row: left.row, lockedMeanwhile: true,
                date: left.date)
            return
        }
    }

    /// The Save button. VoiceOver hears the end: the button and "Not Saved" go away, a failure is an alert.
    func startSave() {
        Task {
            if case .saved = await save() {
                announce(String(localized: "Changes saved"))
            }
        }
    }

    /// Saves the open vault. The row of the vault names its backups and, by its bookmark, says where the file is now (#279). A vault
    /// that the list could not record gets another try, and is not saved without: its backup would be out of reach.
    @discardableResult
    func save() async -> UnlockModel.SaveOutcome {
        guard unlock.hasUnsavedChanges else { return .nothingToSave }
        guard let task = saveTask() else { return .alreadySaving }
        return await task.value
    }

    /// The vault locks by itself: the delay, or the device (docs/DECISIONS.md `security.autolock_unsaved`). Unsaved changes
    /// are saved, and the vault locks at once: the save has what it needs once started, and nothing waits for it. How it
    /// ended is said on the locked screen, as is an editor whose changes were not confirmed: those are not saved. A save that
    /// failed before is tried again: the file may be back.
    func lockByItself() {
        let hadDraft = unlock.hasDraft
        lockSave = saveTask()
        lockOpenVault()
        if hadDraft { unlock.draftLost = true }
        guard let lockSave else { return }
        Task {
            // The unlock screen changes its line; VoiceOver hears it too, not from a phone that is put away.
            if case .saved = await lockSave.value, !unlock.isInBackground {
                announce(String(localized: "Your changes were saved."))
            }
        }
    }

    /// Starts to save the open vault, then takes note of the new file. Nil: nothing to save, or a save under way does it.
    private func saveTask() -> Task<UnlockModel.SaveOutcome, Never>? {
        guard let url = unlock.fileURL else { return nil }
        let row = openRow?.id
        let vaults = vaults
        guard let save = unlock.startSave(for: row, addRow: { await vaults.add(url) }) else { return nil }
        return Task {
            let outcome = await save.value
            // The save put a new file in place of the old one: the row takes its bookmark, date and size, or the next move
            // would not be followed. Not an open: the row keeps the date of the last one.
            if case .saved(let url) = outcome, let row = row ?? vaults.record(of: url)?.id { await vaults.recordSaved(url, row: row) }
            return outcome
        }
    }

    /// Where the file of the vault on screen is now, from its row's bookmark; nil: not known.
    func currentFile() async -> URL? {
        guard let record = openRow, case .url(let url) = await vaults.resolve(record) else { return nil }
        return url
    }

    /// The row of the vault on screen: by its id, else by its file, since saving the list can give a row the id of an
    /// older saved one (`VaultsModel.merge`).
    private var openRow: VaultRecord? {
        let records = vaults.library.records
        if let record = records.first(where: { $0.id == row }) { return record }
        return unlock.fileURL.flatMap(vaults.record)
    }
}
