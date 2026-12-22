// SPDX-License-Identifier: MPL-2.0
import Accessibility
import Foundation

/// Saving the open vault (docs/DECISIONS.md ui.save_button, docs/lots/LOT-041-write-protocol.md part 3).
extension VaultSession {
    /// The Save button. VoiceOver hears the end: the button and "Not Saved" go away, a failure is an alert.
    func startSave() {
        Task {
            if case .saved = await save() {
                AccessibilityNotification.Announcement(String(localized: "Changes saved")).post()
            }
        }
    }

    /// Saves the open vault. The row of the vault names its backups and, by its bookmark, says where the file is now (#279). A vault
    /// that the list could not record gets another try, and is not saved without: its backup would be out of reach.
    @discardableResult
    func save() async -> UnlockModel.SaveOutcome {
        guard unlock.hasUnsavedChanges, let url = unlock.fileURL else { return .nothingToSave }
        guard let id = openRow?.id ?? (try? vaults.recordOpened(url)) else {
            return unlock.refuseSave(.backup(.failed("not in My Vaults")))
        }
        let outcome = await unlock.save(for: id)
        // The save put a new file in place of the old one: the row takes its bookmark, date and size, or the next move
        // would not be followed. Not an open: the row keeps the date of the last one.
        if case .saved(let url) = outcome, let record = vaults.library.records.first(where: { $0.id == id }) {
            _ = try? vaults.recordOpened(url, at: record.lastOpened ?? .now, row: id)
        }
        return outcome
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
        let key = unlock.fileURL?.standardizedFileURL.path(percentEncoded: false)
        return records.first { $0.key == key }
    }
}
