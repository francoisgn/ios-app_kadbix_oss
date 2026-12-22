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
        /// iOS ended the background time before the file was replaced: nothing was written to it. In `saveFailure` too.
        case timeUp
        /// The reason is in `saveFailure` too.
        case failed(VaultWriteError)
    }

    /// Why a save did not land.
    enum SaveProblem: Equatable, Sendable {
        case write(VaultWriteError)
        /// iOS stopped the save in the background, before the file was replaced.
        case timeUp
    }

    /// A save that did not land, for the alert.
    struct SaveFailure: Equatable, Sendable {
        let problem: SaveProblem
        /// The vault's title when the save started: another vault may be on screen when it ends. Its file's name once it
        /// is locked: the database's own name is part of what is encrypted.
        var vault: String
        /// The vault locked since: its edits are gone from memory.
        var lockedMeanwhile: Bool
    }

    /// The end of a save that outlived the lock of its vault, for the unlock screen.
    enum LateSave: Equatable, Sendable { case saving, saved }

    /// A save under way: the vault it is of, by its row and by every place its file is known at.
    struct RunningSave {
        let open: Int
        let vault: VaultRecord.ID
        var places: Set<String>
        let task: Task<SaveOutcome, Never>
    }

    /// Whether the open vault's file is of a version and with a cipher the engine writes (not KDBX 3.1,
    /// docs/DECISIONS.md `format.kdbx31_save`). Otherwise a save is refused, and the screen says so before.
    var canBeSaved: Bool {
        guard let database else { return false }
        return database.saveSettings != nil && (try? KDBXDatabase.outputVersion(for: database)) != nil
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
            let finished = keepRunning { control.stop(.timeUp) }
            defer { finished() }
            let result = await control.value { @MainActor in
                let url = await self.follow(url, open: open)
                let request = VaultSaveRequest(
                    database: database, context: saving, url: url, presenter: self.isOpen(open) ? self.presenter : presenter,
                    vault: vault, backups: backups)
                return (url, await write(request, control))
            }
            return ended(result?.1, stop: control.stopReason, at: result?.0 ?? url, open: open, title: title)
        }
        saves.append(RunningSave(open: open, vault: vault, places: [Self.place(url)], task: task))
        return await task.value
    }

    /// "Stop": ends the wait for a provider or another program, unless the file is already being replaced.
    func stopSaving() {
        saveControl?.stop()
    }

    /// A save that cannot even start.
    func refuseSave(_ error: VaultWriteError) -> SaveOutcome {
        saveFailure = SaveFailure(problem: .write(error), vault: title, lockedMeanwhile: false)
        return .failed(error)
    }

    /// The vault that open number `open` gave is still the open one.
    private func isOpen(_ open: Int) -> Bool { database != nil && opens == open }

    private func replaceStarted(_ open: Int) {
        if isOpen(open) { canStopSaving = false }
    }

    private func ended(
        _ result: Result<VaultFingerprint, VaultWriteError>?, stop: SaveControl.StopReason?, at url: URL, open: Int, title: String
    ) -> SaveOutcome {
        let isOnScreen = fileURL.flatMap(runningSave)?.open == open
        saves.removeAll { $0.open == open }
        let isOpen = isOpen(open)
        if isOpen { forgetSave() }
        if isOnScreen { lateSave = nil }
        let vault = isOpen ? title : Self.fileName(url)
        switch result {
        case nil, .failure(.serialization(.cancelled)):
            guard stop == .timeUp else { return .stopped }
            // Nobody asked for this one: said on return, or a locked vault would look as if the save had landed.
            saveFailure = SaveFailure(problem: .timeUp, vault: vault, lockedMeanwhile: !isOpen)
            return .timeUp
        case .success(let written):
            if isOpen {
                saving?.fingerprint = written
                hasUnsavedChanges = false
                fileChangedElsewhere = false
                nextSaveWouldFail = false
            } else if isOnScreen {
                lateSave = .saved
            }
            return .saved(url)
        case .failure(let error):
            if isOpen { nextSaveWouldFail = !error.canBeRetried }
            saveFailure = SaveFailure(problem: .write(error), vault: vault, lockedMeanwhile: !isOpen)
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
        while let save = runningSave(of: chosen)?.task, !Task.isCancelled {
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
        // Locked meanwhile or not: an unlock at the new place waits for this save too.
        if let index = saves.firstIndex(where: { $0.open == open }) { saves[index].places.insert(Self.place(found)) }
        if isOpen(open) {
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

    /// The save under way of the vault on screen, whose file is `url`: by its row too, since a file that moved is known at
    /// its new place only once that save has looked it up.
    func runningSave(of url: URL) -> RunningSave? {
        let place = Self.place(url)
        let row = rowOnScreen?()
        return saves.first { $0.vault == row || $0.places.contains(place) }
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
