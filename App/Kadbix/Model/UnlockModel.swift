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
    typealias Opener = @Sendable (URL, Credentials) async -> Result<Database, DatabaseOpenError>

    private(set) var fileURL: URL?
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
    /// Why biometric unlock did not happen, said on the screen (#32: "explain why").
    enum BiometricNotice: Equatable, Sendable {
        /// The stored password is gone (re-enrolled, passcode removed): offered again after the next unlock.
        case reset
        /// Locked out, turned off or not allowed for the app right now.
        case unavailable
    }

    var biometricNotice: BiometricNotice?
    /// A remembered key file that arrived while an unlock ran: applied if that unlock fails (review round 3).
    private var heldRememberedKeyFile: (result: RememberedKeyFile, vault: URL)?
    private(set) var phase = Phase.noFile
    /// The open database (LOT-040): the editors change it in memory; nil unless a vault is open. `phase` carries its
    /// outline, rebuilt after each edit.
    private(set) var database: Database?
    /// Edits applied to `database` since it opened and not written to the file: saving is LOT-041 (#40). They are
    /// lost when the vault locks, and the screens say so (docs/lots/LOT-040-edit-screens.md, part 3).
    private(set) var hasUnsavedChanges = false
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
    /// The open in progress, if any (tests await it).
    private(set) var openTask: Task<Void, Never>?
    private let open: Opener

    init(open: @escaping Opener = UnlockModel.openFile) {
        self.open = open
    }

    /// The file the user picked in the Files app (ADR 0004: storage through the Files app, any provider).
    func choose(_ url: URL, keyFile: URL? = nil) {
        lock()
        fileURL = url
        keyFileURL = keyFile
        rememberedKeyFileMissing = false
        keyFileSetByUser = false
        heldRememberedKeyFile = nil
        biometryKind = nil
        biometricNotice = nil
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

    /// Opens the chosen file off the main actor; the password leaves the field as soon as it is used.
    func unlock() {
        // Not while open either: reopening would drop the edits in memory (review of #211).
        guard let url = fileURL, phase != .opening, database == nil else { return }
        let credentials = Credentials(password: password, keyFile: keyFileURL)
        self.password = ""
        phase = .opening
        let open = open
        openTask = Task {
            // The engine polls `Task.isCancelled` of the task it runs on: cancelling this one cancels that one.
            let work = Task.detached(priority: .userInitiated) { await open(url, credentials) }
            let result = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
            // A lock (or another file) came first: the late result must not replace that state.
            guard !Task.isCancelled else { return }
            switch result {
            case .success(let database):
                // Only a password that opened the vault may be offered for biometric unlock.
                biometricCandidate = credentials.password.isEmpty ? nil : credentials.password
                rememberedKeyFileMissing = false
                heldRememberedKeyFile = nil
                self.database = database
                uneditableUUIDs = database.uneditableUUIDs
                hasUnsavedChanges = false
                opens += 1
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

    /// The vault screen's title (#114): the open database's title, else the chosen file's name.
    var title: String {
        if case .opened(let outline) = phase { return outline.title(fileURL: fileURL) }
        return fileURL?.deletingPathExtension().lastPathComponent ?? ""
    }

    /// Forgets the opened database and stops an open in progress.
    func lock() {
        openTask?.cancel()
        openTask = nil
        password = ""
        biometricCandidate = nil
        // Unsaved edits go with the database (saving is LOT-041, #40): the vault screen says so before the user locks.
        database = nil
        uneditableUUIDs = []
        hasUnsavedChanges = false
        phase = fileURL == nil ? .noFile : .locked
        // An unlock cancelled while a remembered key file arrived: offer it now.
        if let held = heldRememberedKeyFile {
            heldRememberedKeyFile = nil
            offerRememberedKeyFile(held.result, for: held.vault)
        }
    }

    /// The app's opener: security-scoped read of the file (fileImporter, ADR 0004), then `DatabaseOpener`.
    nonisolated static func openFile(_ url: URL, credentials: Credentials) async -> Result<Database, DatabaseOpenError> {
        var keyFile: KeyFile?
        if let keyURL = credentials.keyFile {
            let scoped = keyURL.startAccessingSecurityScopedResource()
            defer { if scoped { keyURL.stopAccessingSecurityScopedResource() } }
            do {
                keyFile = try KeyFile(contentsOf: keyURL)
            } catch {
                return .failure(DatabaseOpenError(keyFile: error))
            }
        }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data: Data
        do {
            data = try Data(contentsOf: url, options: .mappedIfSafe)
        } catch {
            return .failure(.unreadable)
        }
        return Result { () throws(DatabaseOpenError) in
            try DatabaseOpener.openDatabase(
                data, password: credentials.password, keyFile: keyFile, options: DatabaseOpener.options())
        }
    }

    // MARK: Edits (LOT-040 part 2)

    /// Whether the object with this UUID can be edited: the vault is open, the UUID names one object of its kind, and no
    /// group above it has a repeated UUID.
    func isEditable(_ id: UUID) -> Bool {
        database != nil && !uneditableUUIDs.contains(id)
    }

    /// A draft of an entry of the open vault; nil when locked, when the entry is not there ("Entry Not Available"),
    /// or when it is not editable (`isEditable`).
    func entryDraft(_ id: UUID) -> EntryDraft? {
        guard isEditable(id) else { return nil }
        return database.flatMap { EntryDraft(editing: id, in: $0) }
    }

    /// A blank draft of a new entry in the group `parent` (EntryDraft: default user name, the vault's protection); nil
    /// when the group is not editable (the entry could land in another group with that UUID, or nowhere).
    func newEntryDraft(in parent: UUID) -> EntryDraft? {
        guard isEditable(parent) else { return nil }
        return database.map { EntryDraft(newEntryIn: parent, of: $0) }
    }

    /// A group of the open vault, as stored, for its editor; nil when it is not editable.
    func group(_ id: UUID) -> Group? {
        guard isEditable(id) else { return nil }
        return database?.group(id)
    }

    /// Applies an entry draft to the open database (in memory, not saved). Throws as `EntryDraft.apply` does, the
    /// database then unchanged; a locked vault refuses it as a missing entry or group. Returns whether it wrote.
    @discardableResult
    func apply(_ draft: EntryDraft, now: Date = .now) throws(EntryDraftError) -> Bool {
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

    /// Replaces a group's own fields (name, notes, tags) through LOT-014 `update(_:now:)`, in memory, not saved.
    func update(_ group: Group, now: Date = .now) throws(DatabaseEditError) {
        guard var copy = database else { throw .unknownGroup(group.uuid) }
        try copy.update(group, now: KDBXTimestamp(now))
        commit(copy)
    }

    /// An edit was applied: the outline shows it and the vault is marked as not saved.
    private func commit(_ database: Database) {
        self.database = database
        uneditableUUIDs = database.uneditableUUIDs
        hasUnsavedChanges = true
        revision += 1
        phase = .opened(DatabaseOutline(database: database))
    }
}
