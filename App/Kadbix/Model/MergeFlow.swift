// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit
import Observation

/// One merge (LOT-042, #41): read the file, compare, let the user choose, save the result. The engine decides everything
/// (`Database.mergePlan`, `MergePlan.merged`). The open vault stays as it is until the save has landed.
@MainActor
@Observable
final class MergeFlow: Identifiable {
    enum Step: Equatable {
        /// The app is not on screen yet.
        case waiting
        case reading
        /// The vault's key does not open the file any more: its own is asked for. With why the last one did not work.
        case locked(DatabaseOpenError?)
        case choosing(MergeListing)
        case saving
        case failed(Failure)
    }

    /// Why nothing was merged. The open vault still has its edits.
    enum Failure: Equatable, Sendable {
        case open(DatabaseOpenError)
        /// The file is another vault, not another version of this one.
        case otherVault
        case save(UnlockModel.SaveProblem)
        /// The open vault changed meanwhile.
        case vaultChanged
    }

    private(set) var step = Step.waiting
    /// The file changed once more, before the merge was saved: what was chosen until then is kept, and the rest is shown.
    private(set) var hasChangedAgain = false
    /// What the user chose; the others take the suggested side.
    private(set) var choices: [MergeConflictID: MergeSide] = [:]
    /// The key of the file, when it is not the vault's. The password leaves the field as soon as it is used; never stored.
    var password = ""
    private(set) var keyFile: URL?

    /// The version to merge into: the open vault, or what was merged already when the file changed again.
    @ObservationIgnored private var mine: Database?
    /// What `mine` is saved with, and the last version it has in common with the file.
    @ObservationIgnored private var context: VaultSaveContext?
    /// The master key was changed in the open vault since the last common version. Kadbix cannot do that yet: a later date that was
    /// there when the vault was opened says nothing.
    @ObservationIgnored private let hasOwnNewKey: Bool
    @ObservationIgnored private var report: MergeReport?
    /// The key typed here last, by its key file, and whether the merge is saved with it.
    @ObservationIgnored private var newKey: TypedKey?
    /// The same, of a merge that was to be merged again: `mine` has that key.
    @ObservationIgnored private var takenKey: TypedKey?
    private struct TypedKey {
        let keyFile: URL?
        var isUsed = false
    }
    @ObservationIgnored private var theirs: OpenedVault?
    @ObservationIgnored private var plan: MergePlan?
    @ObservationIgnored private let state: UnlockModel.EditState
    @ObservationIgnored private(set) var isClosed = false
    /// The work under way (tests await it).
    @ObservationIgnored private(set) var task: Task<Void, Never>?

    private let unlock: UnlockModel
    @ObservationIgnored private weak var parent: MergeModel?

    /// Nil: no vault is open.
    init?(parent: MergeModel) {
        let unlock = parent.unlock
        guard let database = unlock.database, let saving = unlock.saving else { return nil }
        self.parent = parent
        self.unlock = unlock
        mine = database
        context = saving
        hasOwnNewKey = saving.base.map { $0.meta.masterKeyChanged != database.meta.masterKeyChanged } ?? false
        state = unlock.editState
    }

    /// Takes this merge off the screen; another one that is there since is not touched. The open vault keeps its edits.
    func dismiss() {
        if parent?.flow === self { parent?.flow = nil }
    }

    /// The app is on screen.
    func start() {
        if step == .waiting, !isClosed { read() }
    }

    // MARK: The file

    private func read() {
        guard let url = unlock.fileURL, let context else { return }
        step = .reading
        let reread = unlock.merging.reread
        open { await reread(url, context) }
    }

    /// Chooses or removes the key file.
    func setKeyFile(_ url: URL?) {
        guard case .locked = step else { return }
        keyFile = url
        step = .locked(nil)
    }

    /// "Unlock": the file, with the key typed here.
    func unlockFile() {
        guard case .locked = step, let url = unlock.fileURL, let openFile = parent?.openFile else { return }
        let credentials = UnlockModel.Credentials(password: password, keyFile: keyFile)
        password = ""
        newKey = TypedKey(keyFile: keyFile)
        step = .reading
        open { await openFile(url, credentials) }
    }

    /// Opens the file off the main actor, then compares.
    private func open(_ work: @escaping @Sendable () async -> Result<OpenedVault, DatabaseOpenError>) {
        begin { [weak self] in
            let running = Task.detached(priority: .userInitiated) { await work() }
            let opened = await withTaskCancellationHandler { await running.value } onCancel: { running.cancel() }
            guard !Task.isCancelled else { return }
            await self?.opened(opened)
        }
    }

    private func opened(_ result: Result<OpenedVault, DatabaseOpenError>) async {
        switch result {
        case .success(let opened): await compare(with: opened)
        case .failure(.wrongPassword): step = .locked(newKey == nil ? nil : .wrongPassword)
        case .failure(let error) where newKey != nil && (error == .keyFileInvalid || error == .keyFileUnreadable):
            step = .locked(error)
        case .failure(let error): step = .failed(.open(error))
        }
    }

    private func compare(with theirs: OpenedVault) async {
        guard let mine, let context else { return }
        let base = context.base
        let compared = await Task.detached(priority: .userInitiated) { () -> (plan: MergePlan, listing: MergeListing)? in
            guard let plan = try? mine.mergePlan(with: theirs.database, base: base) else { return nil }
            return (plan, MergeListing(plan))
        }.value
        guard !Task.isCancelled else { return }
        // The only refusal possible here: the root groups differ.
        guard let compared else { return step = .failed(.otherVault) }
        self.theirs = theirs
        plan = compared.plan
        choices = [:]
        step = .choosing(compared.listing)
    }

    // MARK: The choice

    /// The side a conflict is settled for.
    func side(of question: MergeListing.Question) -> MergeSide { choices[question.id] ?? question.suggested }

    func choose(_ side: MergeSide, for question: MergeListing.Question) {
        guard case .choosing = step else { return }
        choices[question.id] = side
    }

    /// "Merge and Save".
    func merge() {
        guard case .choosing(let listing) = step, let plan, let theirs else { return }
        step = .saving
        let (choices, report, context) = (choices, report, contextToSave(plan, theirs))
        begin { [weak self] in
            let merged = await Task.detached(priority: .userInitiated) {
                try? MergedVault(plan, choices: choices, context: context, earlier: report)
            }.value
            guard !Task.isCancelled, let self else { return }
            guard let merged, unlock.editState == state, !unlock.isSaving, let save = parent?.save else {
                return step = .failed(.vaultChanged)
            }
            ended(await save(merged), of: merged, listing)
        }
    }

    /// The file's key, which was just typed: a password changed elsewhere must not come back in silence, whatever the clocks say.
    /// The open vault's only when it was changed here since, and later.
    private func contextToSave(_ plan: MergePlan, _ theirs: OpenedVault) -> VaultSaveContext {
        guard newKey != nil else { return theirs.saving }
        guard hasOwnNewKey, plan.keyChange == .mine, var kept = context else {
            newKey?.isUsed = true
            return theirs.saving
        }
        kept.fingerprint = theirs.saving.fingerprint
        return kept
    }

    private var usedKey: TypedKey? { newKey?.isUsed == true ? newKey : takenKey }

    private func ended(_ outcome: UnlockModel.SaveOutcome, of merged: MergedVault, _ listing: MergeListing) {
        // Locked meanwhile: the unlock screen says how that save ended.
        guard !isClosed else { return }
        switch outcome {
        case .saved:
            if let key = usedKey { parent?.keyChanged(key.keyFile) }
            parent?.announce(String(localized: "Changes merged and saved"))
            dismiss()
        case .failed(.conflict):
            // Step 4 of LOT-016: what was decided is not asked again.
            (mine, context, report) = (merged.database, merged.context, merged.report)
            (takenKey, newKey, hasChangedAgain) = (usedKey, nil, true)
            read()
        case .failed(let error): step = .failed(.save(.write(error)))
        case .timeUp: step = .failed(.save(.timeUp))
        case .stopped: step = .choosing(listing)
        case .alreadySaving, .nothingToSave: step = .failed(.vaultChanged)
        }
    }

    /// "Try Again".
    func tryAgain() {
        guard case .failed(let failure) = step else { return }
        switch failure {
        case .save:
            // The same comparison, with what was chosen: a file that changed since is a conflict again.
            guard let plan else { return }
            step = .choosing(MergeListing(plan))
        case .open, .otherVault: read()
        case .vaultChanged: _ = parent?.open()
        }
    }

    // MARK: Waiting and leaving

    /// "Stop", while it is saved: ends the wait for a storage service, before the file is replaced.
    func stop() {
        if step == .saving, !isClosed { unlock.stopSaving() }
    }

    var canStop: Bool { step == .saving && unlock.canStopSaving }
    /// It can go away by Cancel; while it is saved it cannot.
    var canClose: Bool { step != .saving }
    /// Nothing the user chose or typed would go with a swipe.
    var canSwipeAway: Bool { canClose && choices.isEmpty && !hasChangedAgain && password.isEmpty && keyFile == nil }

    /// Off the screen, or the vault locked. A save under way goes on: it holds the whole merge.
    func close() {
        guard !isClosed else { return }
        isClosed = true
        task?.cancel()
        password = ""
        keyFile = nil
        (newKey, takenKey) = (nil, nil)
        (mine, context, theirs, plan) = (nil, nil, nil, nil)
        choices = [:]
        // What was listed too: the sheet can be on screen for a moment more.
        step = .waiting
    }

    private func begin(_ work: @escaping @MainActor () async -> Void) {
        task = Task { if !Task.isCancelled { await work() } }
    }
}
