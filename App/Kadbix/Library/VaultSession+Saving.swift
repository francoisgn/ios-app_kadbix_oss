// SPDX-License-Identifier: MPL-2.0
import Foundation

/// Saving the open vault (docs/DECISIONS.md ui.save_button, docs/lots/LOT-041-write-protocol.md part 3).
extension VaultSession {
    /// The session of the app itself.
    static func app() -> VaultSession {
        VaultSession(vaults: VaultsModel(), unlock: UnlockModel(), journal: .app)
    }

    /// What an earlier launch left to say of a save (#286), one alert after the other, the latest first; asked when the app
    /// comes on screen, and when a vault opens, before a save of it can take the record's place. A save that landed is no
    /// alert: its unlock screen says it (`UnlockModel.lateSave`).
    func tellSaveCutShort() {
        // While the list is not known, a record cannot be given its vault's name: kept for later.
        guard vaults.canSave, let journal = unlock.journal else { return }
        let records = vaults.library.records
        journal.keep(only: Set(records.map(\.id)))
        let told = unlock.unreadFailures.filter { $0.open == nil }.compactMap(\.failure.row)
        for left in journal.takeDisplaced() + journal.leftovers().filter({ !told.contains($0.row) }) {
            guard let record = records.first(where: { $0.id == left.row }) else { continue }
            unlock.tell(left, of: UnlockModel.fileName(URL(filePath: record.name)))
        }
    }

    /// The Save button. VoiceOver hears the end: the button and "Not Saved" go away, a failure is an alert.
    func startSave() {
        Task {
            let before = unlock.merging.report
            if case .saved = await save() {
                announce(unlock.merging.report == before
                    ? String(localized: "Changes saved") : String(localized: "Changes merged and saved"))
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
    /// failed before is tried again: the file may be back. Not one refused for its size, unless an edit came since (#319).
    func lockByItself() {
        let hadDraft = unlock.hasDraft
        lockSave = saveTask(automatic: true)
        lockCreation()
        lockOpenVault()
        if hadDraft { unlock.draftLost = true }
        // Its own save, or the one that leaving the app started and that still runs.
        guard let save = lockSave ?? unlock.quietSave else { return }
        Task {
            // The unlock screen changes its line; VoiceOver hears it too, not from a phone that is put away.
            if case .saved = await save.value, !unlock.isInBackground {
                announce(String(localized: "Your changes were saved."))
            }
        }
    }

    /// The app leaves the screen: unsaved changes are saved, and the vault stays open (docs/DECISIONS.md
    /// `storage.save_on_leaving`). The lock that may follow finds this save running. Not tried for a file that Kadbix cannot
    /// write in place (KDBX 3.1…): Not Saved says so all along.
    func saveOnLeaving() {
        merges.appLeft()
        // With the merge screen up the conflict is known, and what the user chooses there would be lost.
        leavingSave = unlock.canBeSaved && merges.flow == nil ? saveTask(quiet: true, automatic: true) : nil
    }

    /// Starts to save the open vault, or `merged` in its place, then takes note of the new file. Nil: nothing to save, or a save
    /// under way does it.
    func saveTask(
        quiet: Bool = false, automatic: Bool = false, merged: MergedVault? = nil
    ) -> Task<UnlockModel.SaveOutcome, Never>? {
        guard let url = unlock.fileURL else { return nil }
        let row = openRow?.id
        let vaults = vaults
        // Not under an open editor, whose draft is of the entry as it was: the conflict waits until it is closed.
        let merges = mergesAutomatically && !(quiet && unlock.editing != nil)
        guard let save = unlock.startSave(
            for: row, quiet: quiet, automatic: automatic, merged: merged, merges: merges,
            addRow: { await vaults.add(url) }) else { return nil }
        return Task {
            let outcome = await save.value
            if case .saved(let url) = outcome, let key = merged?.newKey, let row = row ?? vaults.record(of: url)?.id {
                await keyChanged(key, of: row)
            }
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
    var openRow: VaultRecord? {
        let records = vaults.library.records
        if let record = records.first(where: { $0.id == row }) { return record }
        return unlock.fileURL.flatMap(vaults.record)
    }
}
