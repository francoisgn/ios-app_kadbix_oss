// SPDX-License-Identifier: MPL-2.0
import Foundation

/// The row of a vault that opened (#399). Its storage service is asked off the main actor and within a limit: the vault is open
/// and can be locked meanwhile.
extension VaultSession {
    /// An open whose row, or key file, is still to be written down.
    struct Unrecorded {
        /// Which open it is (`UnlockModel.opens`): an answer about an earlier one is dropped.
        let opens: Int
        let url: URL
        /// The row the open started from, if any.
        let row: VaultRecord.ID?
        let date: Date
        /// Face ID / Touch ID waits for the row.
        var waitsForRow: Bool
    }

    /// The vault at `url` opened: it joins or updates its row.
    func recordOpen(_ url: URL) {
        let start = row
        row = openRow?.id
        // A password that is stored already is kept in step at once. To offer it waits for the row: another row of the same file,
        // which merges into this one, can have said no. So does all while the saved list cannot be read.
        let waitsForRow = openRow?.biometrics != .enabled || !vaults.canSave
        if !waitsForRow { biometricsAfterUnlock() }
        tellSaveCutShort()
        record(Unrecorded(opens: unlock.opens, url: url, row: start, date: .now, waitsForRow: waitsForRow))
    }

    /// The app comes back: a service that had not answered is asked again.
    func recordAgain() {
        guard let open = unrecorded, isStillOpen(open) else { return }
        record(open)
    }

    private func isStillOpen(_ open: Unrecorded) -> Bool { isOpened && unlock.opens == open.opens }

    private func record(_ open: Unrecorded) {
        unrecorded = nil
        recording = Task { [weak self] in
            guard let self else { return }
            var hasRow = false
            let isComplete = await vaults.list(
                open.url, keyFile: { self.unlock.keyFileURL }, at: open.date, row: open.row, if: { self.isStillOpen(open) },
                then: { self.isStillOpen(open) },
                listed: {
                    hasRow = true
                    self.recorded(open, as: $0)
                })
            guard !isComplete, isStillOpen(open) else { return }
            // The password waits no longer: without a row it is dropped, and asked about again after the next unlock.
            if open.waitsForRow, !hasRow { offerBiometrics() }
            unrecorded = open
            unrecorded?.waitsForRow = false
        }
    }

    /// The vault has its row.
    private func recorded(_ open: Unrecorded, as id: VaultRecord.ID) {
        row = id
        listed(open.url)
        // The saved list may have become readable with it.
        tellSaveCutShort()
        if open.waitsForRow { offerBiometrics() }
    }

    /// Later than the unlock: SwiftUI drops an alert asked for while something else is up.
    private func offerBiometrics() {
        if isBusyOnScreen, openRow?.biometrics != .enabled {
            _ = unlock.takeBiometricCandidate()
        } else {
            biometricsAfterUnlock()
        }
    }

    /// The user went on in the vault before its service answered.
    private var isBusyOnScreen: Bool {
        path != [.vault] || editor != nil || imports.isPicking || imports.askingToSave || imports.flow != nil || merges.flow != nil
            || places.picker != nil || places.question != nil || places.notice != nil || leaveRefused || confirmingLock
    }
}
