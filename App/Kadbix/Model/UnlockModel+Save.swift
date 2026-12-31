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

    /// A failure that nobody has read yet.
    struct UnreadFailure: Equatable, Identifiable, Sendable {
        let id: UUID
        /// The open whose edits it is about; nil: an earlier launch. Only a later save of the same edits can settle it.
        let open: Int?
        let date: Date
        var failure: SaveFailure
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
        /// Started because the app left the screen, not asked for.
        let isQuiet: Bool
        /// It saves a merge from the merge screen, which tells how it ended.
        var isMerge = false
        let control: SaveControl
        /// It replaces the file: it can no longer be stopped.
        var isReplacing = false
        let task: Task<SaveOutcome, Never>
    }

    /// Whether the open vault's file is of a version and with a cipher the engine writes (not KDBX 3.1,
    /// docs/DECISIONS.md `format.kdbx31_save`). Otherwise a save is refused, and the screen says so before.
    var canBeSaved: Bool {
        guard let database else { return false }
        return database.saveSettings != nil && (try? KDBXDatabase.outputVersion(for: database)) != nil
    }

    /// Whether the next save may work: the format can be written, and the last save did not fail for good.
    var saveCanWork: Bool { canBeSaved && !nextSaveWouldFail }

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
    /// saved, since its backup would be out of reach. `quiet`: `RunningSave.isQuiet`. `automatic`: nobody asked for it, so
    /// after a refusal for the size with no edit since, it ends the same way without the writer (#319). `merged`: saved in place
    /// of the open vault, which becomes it once it has landed (#41). `merges`: `AutomaticMerge`. Nil: nothing to save, or a save
    /// under way already takes the edits.
    func startSave(
        for vault: VaultRecord.ID?, quiet: Bool = false, automatic: Bool = false, merged: MergedVault? = nil, merges: Bool = false,
        addRow: @escaping AddRow = { nil }
    ) -> Task<SaveOutcome, Never>? {
        guard let database = merged?.database ?? database, let saving = merged?.context ?? saving, let url = fileURL,
              hasUnsavedChanges else { return nil }
        // A save that was stopped does not take the edits, even while it has yet to end.
        guard !isSaving || saves.last(where: { $0.open == opens })?.control.isStopped == true else { return nil }
        let (id, open) = (UUID(), opens)
        let control = SaveControl(onReplace: { [weak self] in
            Task { @MainActor in self?.replaceStarted(id) }
        })
        isSaving = true
        leavingRow = nil
        // Before anything of the save: iOS may close the app at any moment of it.
        let isKnownTooLarge = automatic && refusedForSize
        if let vault { journal?.write(fileInDoubt ?? (isKnownTooLarge ? .tooLarge : .underway), for: vault) }
        let (title, presenter, write, backups) = (title, presenter, write, backups)
        let alone = merges && merged == nil
            ? saving.base.map { [reread = merging.reread] in AutomaticMerge(base: $0, reread: reread, write: write) } : nil
        let finished = keepRunning { control.stop(.timeUp) }
        let task = Task { () -> SaveOutcome in
            defer { finished() }
            let end = await control.value { @MainActor () -> SaveEnd in
                if isKnownTooLarge { return SaveEnd(url: url, result: .failure(.replace(.tooLarge))) }
                let url = await self.follow(url, save: id)
                guard let row = await self.row(vault, of: id, orElse: addRow) else {
                    return SaveEnd(url: url, result: .failure(.backup(.failed("not in My Vaults"))))
                }
                let request = VaultSaveRequest(
                    database: database, context: saving, url: url, presenter: self.isOpen(open) ? self.presenter : presenter,
                    vault: row, backups: backups)
                let result = await write(request, control)
                guard let alone, case .failure(let error) = result else {
                    return SaveEnd(url: url, result: result, merged: merged)
                }
                let end = await alone.run(after: error, of: request, control)
                return SaveEnd(url: url, result: end.result, merged: end.merged)
            }
            return ended(id, end, stop: control.stopReason, at: end?.url ?? url, title: title)
        }
        saves.append(RunningSave(
            id: id, open: open, vault: vault, places: [Self.place(url)], doubt: fileInDoubt, isQuiet: quiet, isMerge: merged != nil,
            control: control, task: task))
        return task
    }

    /// What the write gave: the file it was for, and the merge that it holds, if any.
    private struct SaveEnd: Sendable {
        let url: URL
        let result: Result<VaultFingerprint, VaultWriteError>
        var merged: MergedVault?
    }

    private func row(_ known: VaultRecord.ID?, of save: UUID, orElse add: AddRow) async -> VaultRecord.ID? {
        if let known { return known }
        let added = await add()
        if let index = saves.firstIndex(where: { $0.id == save }) { saves[index].vault = added }
        if let added { journal?.write(.underway, for: added) }
        return added
    }

    /// The save of the vault on screen, open or locked, has not started to replace the file: `stopSaving()` still ends it.
    var canStopSaving: Bool {
        guard let save = fileURL.flatMap(runningSave) else { return false }
        return !save.isReplacing && !save.control.isStopped
    }

    /// The save of the vault on screen that leaving the app started, while it runs.
    var quietSave: Task<SaveOutcome, Never>? {
        fileURL.flatMap(runningSave).flatMap { $0.isQuiet ? $0.task : nil }
    }

    /// "Stop": ends the wait for a provider or another program, unless the file is already being replaced. From then on that
    /// save writes nothing to the file, whenever its thread comes back (`SaveControl`), so the vault may be opened again.
    func stopSaving() {
        fileURL.flatMap(runningSave)?.control.stop()
    }

    /// The vault that open number `open` gave is still the open one.
    func isOpen(_ open: Int) -> Bool { database != nil && opens == open }

    private func replaceStarted(_ id: UUID) {
        if let index = saves.firstIndex(where: { $0.id == id }) { saves[index].isReplacing = true }
    }

    private func ended(
        _ id: UUID, _ end: SaveEnd?, stop: SaveControl.StopReason?, at url: URL, title: String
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
        switch end?.result {
        case nil, .failure(.serialization(.cancelled)):
            guard stop == .timeUp else {
                recordWhatIsUnsaid(of: save.vault)
                return .stopped
            }
            // Nobody asked for this one: said on return, or a locked vault would look as if the save had landed.
            missed(.timeUp, of: vault, save, isOpen: isOpen)
            return .timeUp
        case .success(let written):
            if isOpen { landed(written, merged: end?.merged) } else if isOnScreen { lateSave = .saved }
            recordLanding(of: save, isOpen: isOpen, report: end?.merged?.report)
            return .saved(url)
        case .failure(let error):
            missed(.write(error), of: vault, save, isOpen: isOpen)
            return .failed(error)
        }
    }

    /// The file holds the open vault's edits, read back. With a merge, the open vault becomes what the file holds.
    private func landed(_ written: VaultFingerprint, merged: MergedVault?) {
        if let merged { take(merged) } else { saving?.base = database }
        saving?.fingerprint = written
        hasUnsavedChanges = false
        fileChangedElsewhere = false
        nextSaveWouldFail = false
        refusedForSize = false
        fileInDoubt = nil
        merging.hasConflict = false
        heardEndings = []
    }

    /// The record of a save that landed. Its edits are in the file: a failure of an earlier try to save them is no longer true.
    private func recordLanding(of save: RunningSave, isOpen: Bool, report: MergeReport?) {
        if let report { merging.say(report, of: save.vault) }
        unreadFailures.removeAll { $0.open == save.open }
        guard isOpen else { return recordWhatIsUnsaid(of: save.vault, otherwise: .saved) }
        guard isInBackground else { return recordWhatIsUnsaid(of: save.vault) }
        // What is still being typed was not saved: closed now, that is what is lost.
        recordWhatIsUnsaid(of: save.vault, otherwise: hasDraft ? .unsaved : .saved)
        if hasDraft { leavingRow = save.vault }
    }

    /// The save did not land: said in an alert.
    private func missed(_ found: SaveProblem, of vault: String, _ save: RunningSave, isOpen: Bool) {
        let ending = SaveJournal.Ending(found)
        // A doubt about the file lasts until a save lands or reads the file back: a conflict after it may be with our own
        // write (#284), and a try that did not reach the file settles nothing.
        let doubt = ending.leavesDoubt ? ending : ending == .previousKept ? nil : save.doubt
        let earlier = unreadFailures.firstIndex { $0.open == save.open }
        if isOpen {
            if case .write(let error) = found {
                nextSaveWouldFail = !error.canBeRetried
                refusedForSize = error == .replace(.tooLarge)
            }
            fileInDoubt = doubt
            if ending == .conflict { merging.hasConflict = true }
        }
        // The user hears how the try they made ended. The doubt, and where the previous version is, come first when the edits
        // are gone, when nobody has read of it, or when they made no try.
        let isUnread = earlier.map { SaveJournal.Ending(unreadFailures[$0].failure.problem) } == doubt
        let problem = ending.leavesDoubt || (isOpen && !isUnread && !save.isQuiet) ? found : doubt?.problem ?? found
        if let row = save.vault { journal?.update(doubt ?? ending, for: row) }
        let isShown = isOpen && isShownByMerge(ending, save, isUnread: earlier != nil)
        if isShown { heardEndings.insert(ending) }
        if isShown || (isOpen && save.isQuiet && earlier == nil && heardEndings.contains(SaveJournal.Ending(problem))) {
            // The changes are still here, Not Saved shows them, and the user knows why: no alert at each return. The record
            // stands until then, in case iOS closes the app.
            if isInBackground { leavingRow = save.vault } else { recordWhatIsUnsaid(of: save.vault) }
            return
        }
        let failure = SaveFailure(problem: problem, vault: vault, row: save.vault, lockedMeanwhile: !isOpen)
        if let earlier {
            unreadFailures[earlier].failure = failure
        } else {
            unreadFailures.append(UnreadFailure(id: UUID(), open: save.open, date: .now, failure: failure))
        }
    }

    /// The open vault is no longer being saved, or is no longer open.
    func forgetSave() {
        isSaving = false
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
        return saves.last { isSameRow($0.vault, row) || $0.places.contains(place) }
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
