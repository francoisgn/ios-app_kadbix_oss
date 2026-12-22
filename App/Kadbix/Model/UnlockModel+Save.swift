// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit

/// Saving the open vault to its file (docs/lots/LOT-041-write-protocol.md, part 3). The write itself runs elsewhere
/// (`VaultSaveQueue`); here is what the open vault is meanwhile, and what each way a save ends changes.
extension UnlockModel {
    /// How a save ended, for its caller.
    enum SaveOutcome: Equatable, Sendable {
        /// The edits are in the file at this URL, read back.
        case saved(URL)
        /// Nothing was asked of the file: no open vault, or nothing to write.
        case nothingToSave
        /// A save of this vault is under way: this one was not started.
        case alreadySaving
        /// The user stopped waiting before the file was replaced: nothing was written to it.
        case stopped
        /// The reason is in `saveFailure` too.
        case failed(VaultWriteError)
    }

    /// A save that did not land, for the alert.
    struct SaveFailure: Equatable, Sendable {
        let error: VaultWriteError
        /// The vault's title when the save started: another vault may be on screen when it ends.
        let vault: String
        /// The vault locked since: its edits are gone from memory.
        var lockedMeanwhile: Bool
    }

    /// Saves the open vault, `vault` naming the folder of its backups. The vault stays readable meanwhile and cannot be
    /// edited. A lock or another file does not end the save: it has all it needs, and ending it would drop the edits.
    /// `hasUnsavedChanges` is false only once the file was read back.
    func save(for vault: VaultRecord.ID) async -> SaveOutcome {
        guard let database, let saving, let url = fileURL, hasUnsavedChanges else { return .nothingToSave }
        guard !isSaving else { return .alreadySaving }
        let open = opens
        let control = SaveControl(onReplace: { [weak self] in
            Task { @MainActor in self?.replaceStarted(open) }
        })
        isSaving = true
        canStopSaving = true
        saveControl = control
        saveFailure = nil
        let (title, presenter, write, backups) = (title, presenter, write, backups)
        let task = Task { () -> SaveOutcome in
            let finished = keepRunning { control.stop() }
            defer { finished() }
            let result = await control.value { @MainActor in
                let url = await self.follow(url, open: open)
                let request = VaultSaveRequest(
                    database: database, context: saving, url: url, presenter: self.isOpen(open) ? self.presenter : presenter,
                    vault: vault, backups: backups)
                return (url, await write(request, control))
            }
            saves = saves.filter { $0.value.open != open }
            return ended(result?.1, at: result?.0 ?? url, open: open, title: title)
        }
        saves[Self.place(url)] = (open, task)
        return await task.value
    }

    /// "Stop": ends the wait for a provider or another program, unless the file is already being replaced.
    func stopSaving() {
        saveControl?.stop()
    }

    /// A save that cannot even start.
    func refuseSave(_ error: VaultWriteError) -> SaveOutcome {
        saveFailure = SaveFailure(error: error, vault: title, lockedMeanwhile: false)
        return .failed(error)
    }

    /// The vault that open number `open` gave is still the open one.
    private func isOpen(_ open: Int) -> Bool { database != nil && opens == open }

    private func replaceStarted(_ open: Int) {
        if isOpen(open) { canStopSaving = false }
    }

    private func ended(
        _ result: Result<VaultFingerprint, VaultWriteError>?, at url: URL, open: Int, title: String
    ) -> SaveOutcome {
        let isOpen = isOpen(open)
        if isOpen { forgetSave() }
        switch result {
        case nil, .failure(.serialization(.cancelled)):
            return .stopped
        case .success(let written):
            if isOpen {
                saving?.fingerprint = written
                hasUnsavedChanges = false
                fileChangedElsewhere = false
            }
            return .saved(url)
        case .failure(let error):
            saveFailure = SaveFailure(error: error, vault: title, lockedMeanwhile: !isOpen)
            return .failed(error)
        }
    }

    /// The open vault is no longer being saved, or is no longer open.
    func forgetSave() {
        isSaving = false
        canStopSaving = false
        saveControl = nil
    }

    // MARK: Where the file is (#279)

    /// The chosen file, ready to be read: a save of it that outlived a lock ended first, or the open would keep the
    /// fingerprint of the file that save replaces; and at its new place when it moved since it was open. Nil: cancelled.
    func readyToOpen(_ chosen: URL) async -> URL? {
        if let save = saves[Self.place(chosen)]?.task {
            // `Task.value` does not end with the task that waits; a stream does.
            let (ended, continuation) = AsyncStream<Void>.makeStream()
            Task {
                _ = await save.value
                continuation.finish()
            }
            for await _ in ended {}
        }
        guard !Task.isCancelled else { return nil }
        guard let found = await located(chosen) else { return Task.isCancelled ? nil : chosen }
        guard !Task.isCancelled else { return nil }
        fileURL = found
        return found
    }

    /// The URL to save to. When the file moved, the model follows it: its URL, its presenter.
    private func follow(_ url: URL, open: Int) async -> URL {
        guard let found = await located(url) else { return url }
        if isOpen(open) {
            if let save = saves[Self.place(url)] { saves[Self.place(found)] = save }
            fileURL = found
            stopPresenting()
            present(found)
        }
        return found
    }

    /// The new place of a file that was open and moved; nil: where it was, or not known. From the row's bookmark, not
    /// from the presenter, whose URL comes with no promise of access. A file in the trash was deleted: a save there would
    /// be said to have worked, then erased with it.
    private func located(_ url: URL) async -> URL? {
        guard mayHaveMoved, let found = await locate?(), Self.place(found) != Self.place(url),
              !found.pathComponents.contains(".Trash") else { return nil }
        return found
    }

    private static func place(_ url: URL) -> String {
        url.resolvingSymlinksInPath().path(percentEncoded: false)
    }

    /// `KeepRunning` in the app: a background task (`BackgroundGrace`).
    static let backgroundTask: KeepRunning = { expired in
        #if os(iOS)
        let task = BackgroundGrace(name: "Kadbix.save", expired: expired)
        task.begin()
        return { task.end() }
        #else
        return {}
        #endif
    }
}
