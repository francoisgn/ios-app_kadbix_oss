// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit
import Observation

/// One import of a KDBX file into the open vault (#252): unlock the file, preview, destination, then `ImportFlow+Run.swift`.
/// The file is only read. It is opened apart from `UnlockModel`: no row in My Vaults, no stored password, and nothing of
/// the open vault changes before the import is saved.
@MainActor
@Observable
final class ImportFlow: Identifiable {
    enum Step: Equatable {
        /// The file, its password and its key file.
        case source
        case opening
        case preview(ImportPreview)
        case running(Stage)
        case ended(Ending)
    }

    enum Stage: Sendable { case importing, saving, checking }

    /// Why the file did not open.
    enum SourceProblem: Equatable, Sendable {
        /// It is the open vault, or an exact copy of it.
        case openVault
        case open(DatabaseOpenError)
        /// The app left the screen: the file was closed.
        case closedOnLeaving
    }

    /// Where the entries go (docs/DECISIONS.md import.destination).
    enum Place: CaseIterable, Sendable { case newGroup, topKeepingGroups, topFlat }

    typealias Save = @MainActor () async -> UnlockModel.SaveOutcome
    /// Opens the vault's file again, as the save left it; nil: it could not be read, or holds something else since.
    typealias ReadBack = @Sendable (URL, VaultSaveContext) async -> Database?

    private(set) var file: URL
    private(set) var keyFile: URL?
    /// Leaves the field as soon as it is used; never stored.
    var password = ""
    var step = Step.source
    private(set) var problem: SourceProblem?
    var place = Place.newGroup
    /// The new group's name.
    var groupName = ""

    // The run (`ImportFlow+Run.swift`, the only other file that sets these).
    /// The opened file, for as long as something may still be imported from it.
    @ObservationIgnored var source: Database?
    /// The content it was opened from: a retry is of the same one only.
    @ObservationIgnored private var sourceContent: VaultFingerprint?
    /// What was imported so far.
    @ObservationIgnored var report: ImportReport?
    /// The entries to import again: their copies differed.
    @ObservationIgnored var toRetry: Set<UUID> = []
    @ObservationIgnored var retriesLeft = ImportFlow.retries
    /// The import to check, once it is saved, and where.
    @ObservationIgnored var toCheck: (result: ImportResult, url: URL)?
    /// The check under way: it reads the vault's file, which a provider can hold.
    @ObservationIgnored var checking: Task<ImportFlow.Checked?, Never>?
    @ObservationIgnored private(set) var isClosed = false
    /// The work under way (tests await it).
    @ObservationIgnored private(set) var task: Task<Void, Never>?

    /// docs/DECISIONS.md import.digest_mismatch.
    static let retries = 2

    let unlock: UnlockModel
    let save: Save
    let readBack: ReadBack
    let announce: @MainActor (String) -> Void
    private let openSource: UnlockModel.Opener
    private let isOpenVault: @MainActor (URL) -> Bool
    @ObservationIgnored private weak var parent: ImportModel?

    init(file: URL, isOpenVault: Bool, parent: ImportModel) {
        self.file = file
        self.parent = parent
        problem = isOpenVault ? .openVault : nil
        unlock = parent.unlock
        save = parent.save
        readBack = parent.readBack
        announce = parent.announce
        openSource = parent.openSource
        self.isOpenVault = parent.isOpenVault
    }

    /// Takes this import off the screen; another one that is there since is not touched.
    func dismiss() {
        if parent?.flow === self { parent?.flow = nil }
    }

    // MARK: The file

    /// "Choose Another File…".
    func choose(_ url: URL) {
        guard step == .source, !isClosed else { return }
        file = url
        keyFile = nil
        password = ""
        // The name proposed for the last file.
        groupName = ""
        problem = isOpenVault(url) ? .openVault : nil
        forgetRetry()
    }

    /// Chooses or removes the key file; what was said of the last try is no longer true.
    func setKeyFile(_ url: URL?) {
        guard step == .source, !isClosed else { return }
        keyFile = url
        if problem != .openVault { problem = nil }
    }

    /// Whether "Unlock" can do something.
    var canOpen: Bool { step == .source && !isClosed && problem != .openVault }

    /// Opens the file off the main actor, as `UnlockModel.unlock()` does, then counts what it would bring.
    func open() {
        guard canOpen else { return }
        let credentials = UnlockModel.Credentials(password: password, keyFile: keyFile)
        password = ""
        problem = nil
        step = .opening
        let (file, openSource) = (file, openSource)
        begin { [weak self] in
            let work = Task.detached(priority: .userInitiated) { await openSource(file, credentials) }
            let opened = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
            guard !Task.isCancelled else { return }
            await self?.opened(opened)
        }
    }

    private func opened(_ result: Result<OpenedVault, DatabaseOpenError>) async {
        switch result {
        case .failure(let error):
            refuse(.open(error))
        case .success(let opened):
            guard let vault = unlock.database, let saving = unlock.saving else { return }
            // The same file by another path, which a storage service can give, has the same bytes. So has an exact copy: it
            // has nothing that the vault does not have.
            guard !opened.saving.fingerprint.sameContents(as: saving.fingerprint) else { return refuse(.openVault) }
            let source = opened.database
            // Unlocked again for a Retry: only what is missing comes, not the whole file a second time.
            if !toRetry.isEmpty {
                if let sourceContent, opened.saving.fingerprint.sameContents(as: sourceContent) {
                    self.source = source
                    return await bring(only: toRetry)
                }
                forgetRetry()
            }
            sourceContent = opened.saving.fingerprint
            let preview = await Task.detached(priority: .userInitiated) { vault.importPreview(of: source) }.value
            guard !Task.isCancelled else { return }
            self.source = source
            if groupName.isEmpty { groupName = Self.proposedName(for: file) }
            step = .preview(preview)
        }
    }

    /// Another file, or another content: a new import, which owes nothing to the last one.
    private func forgetRetry() {
        report = nil
        toRetry = []
        toCheck = nil
        retriesLeft = Self.retries
    }

    /// Back to the file, with the reason.
    func refuse(_ problem: SourceProblem) {
        self.problem = problem
        step = .source
    }

    static func proposedName(for file: URL, on date: Date = .now) -> String {
        String(localized: "Import \(UnlockModel.fileName(file)) \(date.formatted(date: .abbreviated, time: .omitted))")
    }

    /// "Cancel" while the file opens: back to its password.
    func cancelOpening() {
        guard step == .opening else { return }
        task?.cancel()
        step = .source
    }

    // MARK: The destination

    /// The new group's name can be stored: not blank, and no character that the file cannot hold (#212).
    var isNameValid: Bool {
        !groupName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && Group(name: groupName).unwritableFields.isEmpty
    }

    /// Whether "Import" can do something.
    var canImport: Bool {
        guard case .preview(let preview) = step, preview.entries > 0 else { return false }
        return place != .newGroup || isNameValid
    }

    // MARK: Leaving

    /// The import can go away by a swipe or Cancel: nothing of it is under way in the vault.
    var canClose: Bool {
        if case .running = step { return false }
        return true
    }

    /// The app left the screen: the file is closed and its password forgotten. A save that started goes on, since it holds
    /// the whole import, and so does its check, which only reads the open vault. Retry stays: it asks for the password again.
    func appLeft() {
        password = ""
        source = nil
        switch step {
        case .opening, .preview, .running(.importing):
            task?.cancel()
            refuse(.closedOnLeaving)
        case .source, .ended, .running(.saving), .running(.checking):
            break
        }
    }

    /// Off the screen, or the vault locked.
    func close() {
        guard !isClosed else { return }
        isClosed = true
        // What is left to say of a save has its alert from now on.
        unlock.toldByImport = nil
        task?.cancel()
        checking?.cancel()
        password = ""
        keyFile = nil
        source = nil
        toCheck = nil
        report = nil
    }

    func begin(_ work: @escaping @MainActor () async -> Void) {
        // Closed, or the app left, before it began: nothing to do.
        task = Task { if !Task.isCancelled { await work() } }
    }
}
