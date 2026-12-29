// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit
import Observation

/// State of the first screen: a chosen file, its password, then the opened outline or why it did not open.
@MainActor
@Observable
final class UnlockModel {
    enum Phase: Equatable {
        case noFile
        case locked
        case opening
        case opened(DatabaseOutline)
        case failed(DatabaseOpenError)
    }

    /// What unlocks a vault: the typed password and the chosen key file, if any (its location, never its content).
    struct Credentials: Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
        var password: String
        var keyFile: URL?

        /// Never shows the password (AGENTS.md §3.8), like `CompositeKey` and `KeyFile`.
        var description: String { "Credentials(keyFile: \(keyFile != nil))" }
        var debugDescription: String { description }
        /// `dump` and debuggers that use the mirror see no password either.
        var customMirror: Mirror { Mirror(self, children: ["hasKeyFile": keyFile != nil], displayStyle: .struct) }
    }

    /// Reads and opens a file with credentials; runs off the main actor. Injected so tests can drive the phases.
    typealias Opener = @Sendable (URL, Credentials) async -> Result<OpenedVault, DatabaseOpenError>

    var fileURL: URL?
    /// The key file chosen for this vault (LOT-023 part 2), kept when the vault locks.
    private(set) var keyFileURL: URL?
    /// The key file remembered for this vault could not be found: the screen asks for it again.
    private(set) var rememberedKeyFileMissing = false
    /// The user chose or removed a key file on this screen: a remembered one arriving later never overrides that.
    private var keyFileSetByUser = false
    /// The password of the last successful unlock, kept only until the session offers (or updates) biometric unlock,
    /// then dropped; never stored or logged (LOT-023 part 3).
    private var biometricCandidate: String?
    /// The biometry offered on this screen for the chosen vault (its password is behind it); nil: none.
    var biometryKind: BiometryKind?
    var biometricNotice: BiometricNotice?
    /// A remembered key file that arrived while an unlock ran: applied if that unlock fails (review round 3).
    private var heldRememberedKeyFile: (result: RememberedKeyFile, vault: URL)?
    private(set) var phase = Phase.noFile
    /// The open database (LOT-040): the editors change it in memory; nil unless a vault is open. `phase` carries its
    /// outline, rebuilt after each edit.
    private(set) var database: Database?
    /// What saving the open vault needs, its key included (LOT-041); nil unless a vault is open, dropped on lock. Kept
    /// out of observation: no screen reads it.
    @ObservationIgnored var saving: VaultSaveContext?
    /// Another program wrote, moved or deleted the open vault's file (a hint: `VaultPresenter`); for the save
    /// screens and the merge (LOT-041 part 3, LOT-042). A save compares the content whatever this says.
    var fileChangedElsewhere = false
    /// Presents the open vault's file while the app is not in the background; the save hands it to `CoordinatedVaultFile`.
    @ObservationIgnored private(set) var presenter: VaultPresenter?
    @ObservationIgnored private(set) var isInBackground = false
    /// Edits applied to `database` and not in the file yet. They are lost when the vault locks, and the screens say so.
    var hasUnsavedChanges = false
    // Saving (`UnlockModel+Save.swift`, the only other file that sets these and the ones above).
    /// The open vault is being saved: it cannot be edited until the save ends.
    var isSaving = false
    /// Why saves did not land, the oldest first. Each one stays until it was read, whatever other saves do meanwhile.
    var unreadFailures: [UnreadFailure] = []
    /// The open whose failures an import on screen tells itself (#252): no alert of them until it is gone; nil: none.
    var toldByImport: Int?
    /// The last save failed in a way the next one would too (`VaultWriteError.canBeRetried`): no screen advises Save then.
    var nextSaveWouldFail = false
    /// The last save was refused because the edits make the vault too large, and nothing was edited since (#319): the answer
    /// depends on the content only. An edit clears it, with `nextSaveWouldFail`.
    var refusedForSize = false
    /// The vault on this screen locked while it was being saved: how that save is doing; nil: nothing to say.
    var lateSave: LateSave?
    /// What the next launch must say of a save (`UnlockModel+Journal.swift`), from the session; nil: nothing is recorded.
    @ObservationIgnored var journal: SaveJournal?
    /// The row recorded when the app left the screen; nil once it is back, or once a save has the record.
    @ObservationIgnored var leavingRow: VaultRecord.ID?
    /// The last save of the open vault left its file in a state that is not known, or damaged: what is recorded then.
    @ObservationIgnored var fileInDoubt: SaveJournal.Ending?
    /// Why the open vault's changes are not saved, as the user has read it: a save on leaving the app does not say it again.
    @ObservationIgnored var heardEndings: Set<SaveJournal.Ending> = []
    /// The editor on screen, if any: a lock drops what was typed there.
    @ObservationIgnored weak var editing: (any UnfinishedEdit)?
    /// The vault locked by itself while an editor held changes that were not confirmed: said until it opens again.
    var draftLost = false
    /// The saves under way. One can outlive a lock: an unlock of its vault waits for it.
    var saves: [RunningSave] = []
    /// The row of the vault on screen, from the session; nil: a new file.
    @ObservationIgnored var rowOnScreen: (@MainActor () -> VaultRecord.ID?)?
    /// Where the open vault's file is now (the session resolves the row's bookmark again); nil: not known.
    @ObservationIgnored var locate: (@MainActor () async -> URL?)?
    /// The chosen file was opened here once: it may have been moved since (#279).
    @ObservationIgnored var mayHaveMoved = false
    typealias Saver = @Sendable (VaultSaveRequest, SaveControl) async -> Result<VaultFingerprint, VaultWriteError>
    /// Keeps the app running in the background for a save, and returns what ends that; `expired`: time is up.
    typealias KeepRunning = @MainActor (_ expired: @escaping @MainActor @Sendable () -> Void) -> @MainActor () -> Void
    let write: Saver
    let backups: URL
    let keepRunning: KeepRunning
    /// Counts successful opens: an edit changes `phase` too, and the session handles each open once.
    private(set) var opens = 0
    /// Bumped by every edit. An edit that keeps every title gives an outline equal to the last one (rows compare by
    /// title), which observers of `phase` are not told about: screens that show an entry read this (review of #211).
    private(set) var revision = 0
    /// UUIDs of the open database an edit cannot be sure to reach (`Database.uneditableUUIDs`): those more than one
    /// group, or more than one entry, has, and everything below such a group. The edit lookups would resolve them to
    /// one object, maybe not the row the user chose, or to none, so they are read-only (review of #211). Computed on
    /// open and after each edit, so a screen asks without walking the tree.
    private(set) var uneditableUUIDs: Set<UUID> = []
    var password = ""
    /// What the unlock screen shows in clear (#318). Here and not in the view, so that every unlock, lock and change of
    /// vault hides it, however it came about.
    var reveal = RevealState<Reveal>()
    /// The one hidden value of that screen.
    enum Reveal: Hashable, Sendable { case password }

    /// The eye button. The master password always hides after 30 s, also when Settings shows an entry's hidden values
    /// until tapped again (docs/DECISIONS.md unlock.reveal_limit).
    func toggleReveal(at now: ContinuousClock.Instant = .now) {
        reveal.toggle(.password, mode: .temporary, at: now)
    }

    /// The open in progress, if any (tests await it).
    private(set) var openTask: Task<Void, Never>?
    private let open: Opener

    init(
        open: @escaping Opener = UnlockModel.openFile, save: @escaping Saver = VaultSaveQueue.run,
        backups: URL = VaultBackupFolder.root, keepRunning: @escaping KeepRunning = UnlockModel.backgroundTask
    ) {
        self.open = open
        write = save
        self.backups = backups
        self.keepRunning = keepRunning
    }

    isolated deinit {
        // The system keeps a registered presenter alive.
        presenter?.stop()
    }

    /// The file the user picked in the Files app (ADR 0004: storage through the Files app, any provider).
    func choose(_ url: URL, keyFile: URL? = nil) {
        lock()
        fileURL = url
        mayHaveMoved = false
        keyFileURL = keyFile
        rememberedKeyFileMissing = false
        keyFileSetByUser = false
        heldRememberedKeyFile = nil
        biometryKind = nil
        biometricNotice = nil
        draftLost = false
        // Landed and not said yet, in this launch or an earlier one.
        let landed = rowOnScreen?().flatMap { journal?.ending(of: $0) } == .saved
        lateSave = runningSave(of: url) != nil ? .saving : landed ? .saved : nil
        phase = .locked
    }

    /// Hands the password of the last successful unlock to the caller, once.
    func takeBiometricCandidate() -> String? {
        defer { biometricCandidate = nil }
        return biometricCandidate
    }

    /// Unlocks with a password read from the Keychain (biometric unlock); the field is not shown it.
    func unlock(withStoredPassword stored: String) {
        // Not over an open vault: the stored password is not even put in the field then (review round 2 of #211).
        guard database == nil else { return }
        password = stored
        unlock()
    }

    /// What looking up the remembered key file gave.
    enum RememberedKeyFile: Equatable, Sendable {
        case found(URL)
        /// The bookmark no longer resolves: the screen says so.
        case notFound
        /// The provider did not answer in time: nothing is said (it may only be slow).
        case unavailable
    }

    /// The key file remembered for `vault`, once resolved. Ignored when another vault was chosen meanwhile, when the
    /// user chose or removed a key file, or while an unlock runs or after it opened; after a failed unlock it is
    /// still offered (the failure is cleared: the next try uses it).
    func offerRememberedKeyFile(_ result: RememberedKeyFile, for vault: URL) {
        guard fileURL == vault, !keyFileSetByUser, keyFileURL == nil else { return }
        switch phase {
        case .locked, .failed: break
        case .opening:
            heldRememberedKeyFile = (result, vault)
            return
        case .noFile, .opened: return
        }
        switch result {
        case .found(let url):
            keyFileURL = url
            if case .failed = phase { phase = .locked }
        case .notFound:
            rememberedKeyFileMissing = true
        case .unavailable:
            break
        }
    }

    /// Chooses or removes the key file; a failure shown for the previous one is cleared.
    func setKeyFile(_ url: URL?) {
        guard phase != .opening else { return }
        keyFileURL = url
        keyFileSetByUser = true
        rememberedKeyFileMissing = false
        if case .failed = phase { phase = .locked }
    }

    /// Opens the chosen file off the main actor; the password leaves the field as soon as it is used. `created`: a vault
    /// that was just created there, already read back and decrypted (LOT-043): its key is not derived again.
    func unlock(with created: OpenedVault? = nil) {
        // Not while open either: reopening would drop the edits in memory (review of #211).
        guard let url = fileURL, phase != .opening, database == nil else { return }
        let chosen = url
        let credentials = Credentials(password: password, keyFile: keyFileURL)
        self.password = ""
        reveal.hideAll()
        phase = .opening
        let open = opener(for: created)
        openTask = Task {
            guard let url = await readyToOpen(chosen) else { return }
            // The engine polls `Task.isCancelled` of the task it runs on: cancelling this one cancels that one.
            let work = Task.detached(priority: .userInitiated) { await open(url, credentials) }
            let result = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
            // A lock (or another file) came first: the late result must not replace that state.
            guard !Task.isCancelled else { return }
            switch result {
            case .success(let opened):
                let database = opened.database
                // Only a password that opened the vault may be offered for biometric unlock.
                biometricCandidate = credentials.password.isEmpty ? nil : credentials.password
                rememberedKeyFileMissing = false
                heldRememberedKeyFile = nil
                self.database = database
                saving = opened.saving
                uneditableUUIDs = database.uneditableUUIDs
                hasUnsavedChanges = false
                lateSave = nil
                forgetLanding()
                draftLost = false
                mayHaveMoved = true
                opens += 1
                present(url)
                phase = .opened(DatabaseOutline(database: database))
            case .failure(let error):
                phase = .failed(error)
                if let held = heldRememberedKeyFile {
                    heldRememberedKeyFile = nil
                    offerRememberedKeyFile(held.result, for: held.vault)
                }
            }
        }
    }

    private func opener(for created: OpenedVault?) -> Opener {
        guard let created else { return open }
        return { _, _ in .success(created) }
    }

    /// Forgets the opened database and stops an open in progress.
    func lock() {
        openTask?.cancel()
        openTask = nil
        password = ""
        reveal.hideAll()
        biometricCandidate = nil
        // Unsaved edits go with the database: the vault screen says so before the user locks. A save under way goes on.
        if isSaving { lateSave = .saving }
        forgetSave()
        nextSaveWouldFail = false
        refusedForSize = false
        fileInDoubt = nil
        heardEndings = []
        editing = nil
        if let fileURL { editsAreGone(from: fileURL) }
        database = nil
        saving = nil
        stopPresenting()
        fileChangedElsewhere = false
        uneditableUUIDs = []
        hasUnsavedChanges = false
        phase = fileURL == nil ? .noFile : .locked
        // An unlock cancelled while a remembered key file arrived: offer it now.
        if let held = heldRememberedKeyFile {
            heldRememberedKeyFile = nil
            offerRememberedKeyFile(held.result, for: held.vault)
        }
    }

    // MARK: Presenting the file (LOT-041 part 2)

    /// Presents the vault that just opened, or once the app is active again when it opened in the background.
    func present(_ url: URL) {
        let open = opens
        presenter = VaultPresenter(url: url) { [weak self] in
            Task { @MainActor in self?.fileChanged(since: open) }
        }
        if !isInBackground { presenter?.start() }
    }

    func stopPresenting() {
        presenter?.stop()
        presenter = nil
    }

    /// A late notice about a vault locked since is dropped, the same file opened again included.
    private func fileChanged(since open: Int) {
        guard database != nil, opens == open else { return }
        fileChangedElsewhere = true
    }

    /// The app left the foreground: a presenter still registered once it is suspended makes every other program that
    /// wants the file wait for it, and the system may end the app (docs/research/PLATFORM.md §4). What changes until
    /// `becameActive` is not heard: the next save compares the content.
    func enteredBackground() {
        isInBackground = true
        recordLeaving()
        presenter?.stop()
    }

    func becameActive() {
        isInBackground = false
        recordReturn()
        presenter?.start()
    }

    // MARK: Edits (LOT-040 part 2)

    /// Applies an entry draft to the open database (in memory, not saved). Throws as `EntryDraft.apply` does, the
    /// database then unchanged; a locked vault refuses it as a missing entry or group. Returns whether it wrote: never
    /// while the vault is being saved (the editors' Done is disabled then).
    @discardableResult
    func apply(_ draft: EntryDraft, now: Date = .now) throws(EntryDraftError) -> Bool {
        guard !isSaving else { return false }
        guard var copy = database else {
            switch draft.target {
            case .existing(let uuid): throw .edit(.unknownEntry(uuid))
            case .new(let parent, _): throw .edit(.unknownGroup(parent))
            }
        }
        guard try draft.apply(to: &copy, now: KDBXTimestamp(now)) else { return false }
        commit(copy)
        return true
    }

    /// Replaces a group's own fields (name, notes, tags) through LOT-014 `update(_:now:)`, in memory, not saved. As
    /// `apply`, it writes nothing and returns false while the vault is being saved.
    @discardableResult
    func update(_ group: Group, now: Date = .now) throws(DatabaseEditError) -> Bool {
        guard !isSaving else { return false }
        guard var copy = database else { throw .unknownGroup(group.uuid) }
        try copy.update(group, now: KDBXTimestamp(now))
        commit(copy)
        return true
    }

    /// An edit was applied: the outline shows it and the vault is marked as not saved.
    func commit(_ database: Database) {
        self.database = database
        uneditableUUIDs = database.uneditableUUIDs
        hasUnsavedChanges = true
        revision += 1
        if refusedForSize { (refusedForSize, nextSaveWouldFail) = (false, false) }
        phase = .opened(DatabaseOutline(database: database))
    }
}
