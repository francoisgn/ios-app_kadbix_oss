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
        /// Or it was stopped, and the save that a lock then started has the edits (`lockSave`).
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
        // Known from a record only (`SaveJournal`), after the app was closed:
        /// The app was closed during the save: how it ended is not known.
        case interrupted
        /// The app was closed in the background with unsaved changes, before any save of them.
        case leftUnsaved
        /// The file could not be reached or written; the code was not recorded.
        case unknownCause
    }

    /// A save that did not land, for the alert.
    struct SaveFailure: Equatable, Sendable {
        let problem: SaveProblem
        /// The vault's title when the save started: another vault may be on screen when it ends. Its file's name once it
        /// is locked: the database's own name is part of what is encrypted.
        var vault: String
        /// Its row, whose record goes once this was read; nil: none.
        var row: VaultRecord.ID?
        /// The vault locked since: its edits are gone from memory.
        var lockedMeanwhile: Bool
        /// When it happened, for one that is said at a later launch.
        var date: Date?
    }

    /// The end of a save that outlived the lock of its vault, for the unlock screen.
    enum LateSave: Equatable, Sendable { case saving, saved }

    /// A save under way: the vault it is of, by its row and by every place its file is known at.
    struct RunningSave {
        /// Tells it from another save of the same open: one the user stopped can still be ending when the next one starts.
        let id: UUID
        let open: Int
        /// Nil while a vault without a row gets one.
        var vault: VaultRecord.ID?
        var places: Set<String>
        /// The save before it left the file in a state that is not known, or damaged (`fileInDoubt`).
        let doubt: SaveJournal.Ending?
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
        guard let task = startSave(for: vault) else { return isSaving ? .alreadySaving : .nothingToSave }
        return await task.value
    }

    /// Gives a vault that My Vaults could not record its row; nil: it still cannot.
    typealias AddRow = @MainActor () async -> VaultRecord.ID?

    /// Starts to save the open vault: when this returns, the save has all it needs and its own background time, so the
    /// caller may lock in the same turn. `vault`: its row; without one, `addRow` is asked, and a vault that gets none is not
    /// saved, since its backup would be out of reach. Nil: nothing to save, or a save under way already takes the edits.
    func startSave(for vault: VaultRecord.ID?, addRow: @escaping AddRow = { nil }) -> Task<SaveOutcome, Never>? {
        guard let database, let saving, let url = fileURL, hasUnsavedChanges else { return nil }
        // A save that was stopped does not take the edits, even while it has yet to end.
        guard !isSaving || saveControl?.isStopped == true else { return nil }
        let (id, open) = (UUID(), opens)
        let control = SaveControl(onReplace: { [weak self] in
            Task { @MainActor in self?.replaceStarted(open) }
        })
        isSaving = true
        canStopSaving = true
        saveControl = control
        saveFailure = nil
        leavingRow = nil
        // Before anything of the save: iOS may close the app at any moment of it.
        if let vault { journal?.write(fileInDoubt ?? .underway, for: vault) }
        let (title, presenter, write, backups) = (title, presenter, write, backups)
        let finished = keepRunning { control.stop(.timeUp) }
        let task = Task { () -> SaveOutcome in
            defer { finished() }
            let result = await control.value { @MainActor in
                let url = await self.follow(url, save: id)
                guard let row = await self.row(vault, of: id, orElse: addRow) else {
                    return (url, Result<VaultFingerprint, VaultWriteError>.failure(.backup(.failed("not in My Vaults"))))
                }
                let request = VaultSaveRequest(
                    database: database, context: saving, url: url, presenter: self.isOpen(open) ? self.presenter : presenter,
                    vault: row, backups: backups)
                return (url, await write(request, control))
            }
            return ended(id, result?.1, stop: control.stopReason, at: result?.0 ?? url, title: title)
        }
        saves.append(RunningSave(id: id, open: open, vault: vault, places: [Self.place(url)], doubt: fileInDoubt, task: task))
        return task
    }

    private func row(_ known: VaultRecord.ID?, of save: UUID, orElse add: AddRow) async -> VaultRecord.ID? {
        if let known { return known }
        let added = await add()
        if let index = saves.firstIndex(where: { $0.id == save }) { saves[index].vault = added }
        if let added { journal?.write(.underway, for: added) }
        return added
    }

    /// "Stop": ends the wait for a provider or another program, unless the file is already being replaced.
    func stopSaving() {
        saveControl?.stop()
    }

    /// The vault that open number `open` gave is still the open one.
    private func isOpen(_ open: Int) -> Bool { database != nil && opens == open }

    private func replaceStarted(_ open: Int) {
        if isOpen(open) { canStopSaving = false }
    }

    private func ended(
        _ id: UUID, _ result: Result<VaultFingerprint, VaultWriteError>?, stop: SaveControl.StopReason?, at url: URL, title: String
    ) -> SaveOutcome {
        guard let save = saves.first(where: { $0.id == id }) else { return .nothingToSave }
        let isOnScreen = fileURL.flatMap(runningSave)?.id == id
        saves.removeAll { $0.id == id }
        // Stopped, and the vault locked before this was known: the save that the lock started takes the edits, and tells.
        if saves.contains(where: { $0.open == save.open }) { return .stopped }
        let isOpen = isOpen(save.open)
        if isOpen { forgetSave() }
        if isOnScreen { lateSave = nil }
        let vault = isOpen ? title : Self.fileName(url)
        switch result {
        case nil, .failure(.serialization(.cancelled)):
            guard stop == .timeUp else {
                recordEnd(nil, of: save.vault)
                return .stopped
            }
            // Nobody asked for this one: said on return, or a locked vault would look as if the save had landed.
            missed(.timeUp, of: vault, save, isOpen: isOpen)
            return .timeUp
        case .success(let written):
            if isOpen { landed(written) } else if isOnScreen { lateSave = .saved }
            recordEnd(.saved, of: save.vault, seen: isOpen && !isInBackground)
            return .saved(url)
        case .failure(let error):
            missed(.write(error), of: vault, save, isOpen: isOpen)
            return .failed(error)
        }
    }

    /// The file holds the open vault's edits, read back.
    private func landed(_ written: VaultFingerprint) {
        saving?.fingerprint = written
        hasUnsavedChanges = false
        fileChangedElsewhere = false
        nextSaveWouldFail = false
        fileInDoubt = nil
    }

    /// The save did not land: said in an alert.
    private func missed(_ found: SaveProblem, of vault: String, _ save: RunningSave, isOpen: Bool) {
        var problem = found
        // After a file left in doubt, a conflict may be with our own write (#284). Once the vault is locked and its edits are
        // gone, the last word is the doubt, and where the previous version is.
        if !isOpen, case .write(.conflict) = found, let doubt = save.doubt?.problem { problem = doubt }
        let ending = SaveJournal.Ending(problem)
        recordEnd(ending, of: save.vault)
        if isOpen {
            if case .write(let error) = problem { nextSaveWouldFail = !error.canBeRetried }
            fileInDoubt = [.notConfirmed, .damaged].contains(ending) ? ending : nil
        }
        saveFailure = SaveFailure(problem: problem, vault: vault, row: save.vault, lockedMeanwhile: !isOpen)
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
    private func follow(_ url: URL, save id: UUID) async -> URL {
        guard let found = await located(url) else { return url }
        // Locked meanwhile or not: an unlock at the new place waits for this save too.
        guard let index = saves.firstIndex(where: { $0.id == id }) else { return found }
        saves[index].places.insert(Self.place(found))
        if isOpen(saves[index].open) {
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
        return saves.first { ($0.vault != nil && $0.vault == row) || $0.places.contains(place) }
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
