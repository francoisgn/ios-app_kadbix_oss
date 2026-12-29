// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit

/// What an import brought, for its last screen.
struct ImportReport: Equatable, Sendable {
    /// The entries now in the vault.
    var imported: Int
    /// The name of the group they are in.
    var group: String
    /// The titles of the entries that did not come: their copies differed from the file, and were removed.
    var missing: [String] = []
    /// The copies that differed are removed from the open vault, and its file still has them: that save did not land.
    var removalUnsaved = false
    /// Why the last retry did not bring them.
    var retryFailure: ImportFlow.Failure?
}

/// The import itself: in memory, saved by the normal write protocol, then checked on the file read again
/// (epic #239 decision 5, docs/DECISIONS.md import.digest_mismatch).
extension ImportFlow {
    enum Ending: Equatable, Sendable {
        /// Every entry is in the vault's file as the source had it.
        case imported(ImportReport)
        /// Some copies differed: removed from the vault, offered again.
        case differing(ImportReport)
        /// Saved, and the file could not be read again to check it.
        case unchecked(ImportReport)
        /// The vault, in memory and on disk, is as before.
        case notImported(Failure)
    }

    /// Why nothing was imported.
    enum Failure: Equatable, Sendable {
        case save(UnlockModel.SaveProblem)
        /// The user stopped the save.
        case stopped
        /// The open vault changed meanwhile, or the engine refused.
        case refused
    }

    /// The vault's file read again, and what each imported entry is there.
    struct Checked: Sendable {
        let vault: Database
        let verification: ImportVerification
    }

    /// "Import".
    func start() {
        guard canImport else { return }
        // Now, not once the task runs: a second tap must find it begun.
        step = .running(.importing)
        begin { [weak self] in await self?.bring(only: nil) }
    }

    /// "Retry": the entries whose copies differed, at most `retries` times. The file is unlocked again when it was closed.
    func retry() {
        guard case .ended(.differing) = step, canRetry else { return }
        guard source != nil else { return refuse(.closedOnLeaving) }
        step = .running(.importing)
        begin { [weak self] in
            guard let self else { return }
            await bring(only: toRetry)
        }
    }

    var canRetry: Bool { retriesLeft > 0 && !toRetry.isEmpty && !unlock.hasUnsavedChanges }

    /// "Try Again" after an import that was not saved: the choices are kept; the file is unlocked again when it was closed.
    func startOver() {
        guard case .ended(.notImported) = step else { return }
        guard let source, let vault = unlock.database else { return refuse(.closedOnLeaving) }
        step = .preview(vault.importPreview(of: source))
    }

    /// "Check Again".
    func checkAgain() {
        guard case .ended(.unchecked) = step, toCheck != nil else { return }
        step = .running(.checking)
        begin { [weak self] in await self?.check() }
    }

    /// "Stop": ends the wait for a storage service, before the file is replaced or while it is read again.
    func stop() {
        // Closed, the save that runs may be of another vault.
        guard !isClosed else { return }
        switch step {
        case .running(.saving): unlock.stopSaving()
        case .running(.checking): checking?.cancel()
        default: break
        }
    }

    var canStop: Bool {
        switch step {
        case .running(.saving): unlock.canStopSaving
        case .running(.checking): true
        default: false
        }
    }

    // MARK: Steps

    func bring(only: Set<UUID>?) async {
        guard let source, let before = unlock.database, !unlock.isSaving, !unlock.hasUnsavedChanges else { return fail(.refused) }
        step = .running(.importing)
        let state = unlock.editState
        let options = ImportOptions(destination: destination(retrying: only != nil), onlySourceEntries: only)
        let imported = await Task.detached(priority: .userInitiated) { () -> (vault: Database, result: ImportResult)? in
            var vault = before
            guard let result = try? vault.importEntries(from: source, options: options, now: KDBXTimestamp(.now)) else { return nil }
            return (vault, result)
        }.value
        // Closed, or the app left: nothing was changed yet.
        guard !Task.isCancelled else { return }
        guard let imported, unlock.editState == state, !unlock.isSaving else { return fail(.refused) }
        unlock.toldByImport = unlock.opens
        if only != nil { retriesLeft -= 1 }
        // From here to the start of the save in one turn: nothing can come between the two.
        unlock.commit(imported.vault)
        step = .running(.saving)
        let after = unlock.editState
        switch await save() {
        case .saved(let url):
            let group = UnlockModel.shownName(imported.vault.group(imported.result.group)?.name)
            report = ImportReport(imported: (report?.imported ?? 0) + imported.result.entries.count, group: report?.group ?? group)
            toCheck = (imported.result, url)
            await check()
        case .failed(let error): undo(to: before, from: after, .save(.write(error)))
        case .timeUp: undo(to: before, from: after, .save(.timeUp))
        case .stopped: undo(to: before, from: after, .stopped)
        case .alreadySaving, .nothingToSave: undo(to: before, from: after, .refused)
        }
    }

    /// The save did not land. When the file is known to be as it was, the open vault goes back to it: no import is left that
    /// the file does not have. Otherwise the import stays as unsaved changes, and the alert of that save says what is known.
    private func undo(to before: Database, from state: UnlockModel.EditState, _ failure: Failure) {
        let isUndone = unlock.undoImport(to: before, from: state)
        guard !isClosed else { return }
        if isUndone { fail(failure) } else { dismiss() }
    }

    private func fail(_ failure: Failure) {
        if var report {
            report.retryFailure = failure
            end(.differing(report))
        } else {
            end(.notImported(failure))
        }
    }

    private func end(_ ending: Ending) {
        guard !isClosed else { return }
        step = .ended(ending)
        announce(String(localized: ImportMessage.title(ending)))
    }

    /// Where a run puts its entries: a retry goes where the first run went.
    private func destination(retrying: Bool) -> ImportDestination {
        switch place {
        case .topKeepingGroups: .rootKeepingFolders
        case .topFlat: .rootFlat
        case .newGroup:
            if retrying, let group = toCheck?.result.group { .group(group) } else { .dedicatedGroup(name: groupName) }
        }
    }

    /// Reads the file again and compares every entry of the last run with what the source had.
    private func check() async {
        guard !isClosed, let (result, url) = toCheck, let context = unlock.saving, let report else { return }
        step = .running(.checking)
        let state = unlock.editState
        let readBack = readBack
        let work = Task.detached(priority: .userInitiated) { () -> Checked? in
            guard let vault = await readBack(url, context), !Task.isCancelled else { return nil }
            return Checked(vault: vault, verification: vault.verifyImport(result))
        }
        checking = work
        let checked = await work.value
        checking = nil
        guard !isClosed else { return }
        guard let checked, unlock.editState == state else { return end(.unchecked(report)) }
        guard !checked.verification.isFullyVerified else {
            self.report?.missing = []
            source = nil
            toRetry = []
            return end(.imported(self.report ?? report))
        }
        await remove(checked, from: report)
    }

    /// The copies that differ from the source leave the vault, on the file as it was read, not on the memory it was written
    /// from: there they may look right. Saved at once, so that the question that follows is asked of a clean file.
    private func remove(_ checked: Checked, from report: ImportReport) async {
        var (vault, report) = (checked.vault, report)
        let failed = checked.verification.items.filter { $0.check != .verified }
        report.missing = failed.map { UnlockModel.shownName(unlock.database?.firstEntry($0.uuid)?.field("Title")?.value.text) }
        report.imported -= failed.count
        report.retryFailure = nil
        toRetry = Set(vault.removeFailedImports(checked.verification, now: KDBXTimestamp(.now)))
        // Also when the file has no copy to remove: the open vault still has it.
        unlock.commit(vault)
        step = .running(.saving)
        if case .saved = await save() {} else { report.removalUnsaved = true }
        guard !isClosed else { return }
        self.report = report
        end(.differing(report))
    }

    /// `ReadBack` in the app: the bytes of the last save only, under file coordination.
    nonisolated static func read(_ url: URL, _ context: VaultSaveContext) async -> Database? {
        let read = try? await CoordinatedRead.run(url) { url in try? VaultFileSnapshot(coordinated: url) }
        guard let snapshot = read, VaultFingerprint(snapshot).sameContents(as: context.fingerprint) else { return nil }
        return try? KDBXDatabase.open(snapshot.contents, key: context.key, options: context.openOptions)
    }
}
