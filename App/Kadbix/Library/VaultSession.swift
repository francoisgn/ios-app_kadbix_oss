// SPDX-License-Identifier: MPL-2.0
import Accessibility
import Foundation
import Observation
import SwiftUI

/// The app's navigation between "My Vaults" and a vault (docs/DECISIONS.md ui.home), kept out of the views so it is
/// tested: which row an open updates (reopen, "Locate…"), the picker, and locking when the user leaves a vault.
@MainActor
@Observable
final class VaultSession {
    enum Route: Hashable {
        case vault
        /// An entry of the open vault (LOT-025).
        case entry(UUID)
    }

    let vaults: VaultsModel
    let unlock: UnlockModel
    var path: [Route] = [] {
        didSet { if path.isEmpty { leave() } }
    }
    var isImporting = false
    /// What the file picker is choosing.
    enum ImportTarget: Equatable { case vault, keyFile }
    private(set) var importTarget = ImportTarget.vault
    /// "Unlock with Face ID next time?", asked once after a vault first opens with a password (LOT-023 part 3).
    struct BiometricOffer: Equatable {
        let row: VaultRecord.ID
        let kind: BiometryKind
    }

    private(set) var biometricOffer: BiometricOffer?
    /// The password the offer would store; kept out of observation, dropped once answered.
    @ObservationIgnored private var offeredPassword: String?
    /// The biometric read running for the vault on screen (tests await it).
    private(set) var biometricRead: Task<Void, Never>?
    /// The vault on screen was unlocked with its stored password (no need to store it again).
    private var unlockedWithBiometrics = false
    /// The remembered key file being resolved for the vault on screen (tests await it).
    private(set) var keyFileLookup: Task<Void, Never>?
    /// The row the vault being opened belongs to (nil: a new file); set when the open starts, used when it succeeds.
    private(set) var row: VaultRecord.ID?
    /// The row "Locate…" is for, while the picker is up; every other action clears it, so a cancelled picker is inert.
    private var locating: VaultRecord.ID?
    /// Bumped by every user action: an open still resolving its bookmark when a newer action came is dropped.
    private var generation = 0
    /// When the open vault locks by itself (LOT-023).
    private let autoLock = AutoLock()
    /// The last open of `unlock` handled by `unlockChanged`: an edit changes the phase too, and is not a new open.
    private var handledOpens = 0

    /// An editor shown as a sheet over the vault (LOT-040): a new entry, or a group. An entry's edit happens in its
    /// detail screen instead (the Edit button, docs/DECISIONS.md `entry.edit_entry_point`).
    enum Editor: Identifiable {
        case newEntry(EntryEditorModel)
        case group(GroupEditorModel)

        var id: ObjectIdentifier {
            switch self {
            case .newEntry(let model): ObjectIdentifier(model)
            case .group(let model): ObjectIdentifier(model)
            }
        }
    }

    /// The sheet's editor; dropped when the vault locks, so no editor outlives it.
    var editor: Editor?

    /// What VoiceOver is told (tests listen).
    @ObservationIgnored var announce: @MainActor (String) -> Void = { AccessibilityNotification.Announcement($0).post() }

    init(vaults: VaultsModel, unlock: UnlockModel) {
        self.vaults = vaults
        self.unlock = unlock
        unlock.rowOnScreen = { [weak self] in self?.row }
        unlock.locate = { [weak self] in await self?.currentFile() }
    }

    /// The scene changed phase: the vault locks when the auto-lock policy says so.
    func scenePhaseChanged(_ phase: ScenePhase, at now: ContinuousClock.Instant = .now) {
        // The delay is chosen when the app leaves, from the vault open then (#32): only the first background counts.
        if phase == .background, autoLock.leftAt == nil {
            autoLock.delay = AutoLock.delay(canReopenWithBiometrics: canReopenWithBiometrics)
        }
        if autoLock.handle(phase, at: now) { lockOpenVault() }
        // The open vault's file is presented only outside the background (LOT-041 part 2).
        switch phase {
        case .background: unlock.enteredBackground()
        case .active: unlock.becameActive()
        default: break
        }
    }

    /// Whether Face ID / Touch ID can reopen the vault on screen: its password is stored behind biometrics and the
    /// device offers biometry now. It may answer yes when the reopen will in fact need the password (biometrics
    /// re-enrolled, which invalidates the Keychain item; the key file's bookmark lost): on purpose, as that only yields
    /// the shorter delay, never a longer one.
    private var canReopenWithBiometrics: Bool {
        guard let row, let record = vaults.library.records.first(where: { $0.id == row }) else { return false }
        return record.biometrics == .enabled && vaults.biometricStore.availableKind() != nil
    }

    /// The device locked (protected data about to become unavailable): the vault locks at once.
    func deviceLocked() {
        lockOpenVault()
    }

    /// Whether a vault is open or opening (the app keeps a short background task then, to hear the device lock).
    var hasOpenVault: Bool {
        switch unlock.phase {
        case .opened, .opening: true
        case .noFile, .locked, .failed: false
        }
    }

    /// Locks whatever state the unlock screen is in: an open vault closes, an open in progress is cancelled, and a
    /// typed password that was never submitted is cleared too (review round 1).
    private func lockOpenVault() {
        // An offer still up when the vault locks (auto-lock, device lock) drops its password: nothing is stored
        // (review of #121, S1). It is asked again after the next unlock.
        biometricOffer = nil
        offeredPassword = nil
        biometricRead?.cancel()
        // In the lock itself, not only through the view's onChange (review of #125).
        popEntries()
        unlock.lock()
    }

    /// "Open Vault": pick a new file.
    func openNew() {
        generation += 1
        locating = nil
        importTarget = .vault
        isImporting = true
    }

    /// "Locate…": pick the file a row should now point to.
    func locate(_ record: VaultRecord) {
        generation += 1
        locating = record.id
        importTarget = .vault
        isImporting = true
    }

    /// "Choose Key File…" on the unlock screen: pick the key file for the vault being unlocked.
    func chooseKeyFile() {
        importTarget = .keyFile
        isImporting = true
    }

    /// The picker returned a file.
    func picked(_ url: URL) {
        if importTarget == .keyFile {
            importTarget = .vault
            unlock.setKeyFile(url)
            return
        }
        generation += 1
        row = locating
        locating = nil
        unlock.choose(url)
        path = [.vault]
        // "Locate…" on a row, or "Open Vault" on a file already listed: offer that row's key file too.
        let key = url.standardizedFileURL.path(percentEncoded: false)
        // The located row first; if it has no key file, the row already listed for that file (they merge on open).
        let candidates = [vaults.library.records.first { $0.id == row }, vaults.library.records.first { $0.key == key }]
        lookUpKeyFile(candidates.compactMap(\.self).first { $0.keyFileBookmark != nil }, for: url)
        // "Open Vault" on a listed file is that row; its biometric unlock is offered as a button (no prompt: the user
        // came through the picker).
        if let record = candidates.compactMap(\.self).first {
            row = row ?? record.id
            _ = prepareBiometrics(record)
        }
    }

    /// Resolves the row's remembered key file without holding up the unlock screen (review round 1: a hung provider
    /// delayed it); a key file that no longer resolves is said on the screen.
    private func lookUpKeyFile(_ record: VaultRecord?, for url: URL) {
        keyFileLookup?.cancel()
        keyFileLookup = nil
        guard let record, record.keyFileBookmark != nil else { return }
        let vaults = vaults
        let unlock = unlock
        keyFileLookup = Task {
            guard let found = await vaults.keyFile(for: record), !Task.isCancelled else { return }
            unlock.offerRememberedKeyFile(found, for: url)
        }
    }

    /// A row was tapped: reopen it from its bookmark, or locate it when the bookmark no longer resolves.
    func open(_ record: VaultRecord) async {
        generation += 1
        let mine = generation
        locating = nil
        let resolution = await vaults.resolve(record)
        // A newer action (another vault, Open Vault, Locate…) superseded this one while the bookmark resolved.
        guard mine == generation else { return }
        switch resolution {
        case .url(let url):
            row = record.id
            unlock.choose(url)
            path = [.vault]
            lookUpKeyFile(record, for: url)
            // A tap on the row of a vault with biometric unlock asks for Face ID / Touch ID at once.
            if prepareBiometrics(record) { unlockWithBiometrics() }
        case .notFound:
            locate(record)
        case .timedOut:
            break // shown on the row; the user can retry or Locate…
        }
    }

    // MARK: Editors (LOT-040 part 2)

    /// "New Entry" in a group: the editor starts from a blank draft (`EntryDraft(newEntryIn:of:)`).
    func newEntry(in group: UUID) {
        guard let draft = unlock.newEntryDraft(in: group) else { return }
        editor = .newEntry(EntryEditorModel(draft: draft, unlock: unlock))
    }

    /// "Edit Group".
    func editGroup(_ id: UUID) {
        guard let group = unlock.group(id) else { return }
        editor = .group(GroupEditorModel(group: group, unlock: unlock))
    }

    /// Whether the entry's screen offers Edit: the vault is open, the entry's UUID names one entry, and no group above
    /// it has a repeated UUID (`UnlockModel.isEditable`). Otherwise Edit could change another row (review of #211).
    func canEditEntry(_ id: UUID) -> Bool {
        unlock.isEditable(id)
    }

    /// The editor of an entry, for its detail screen's Edit button; nil when locked or not found.
    func entryEditor(_ id: UUID) -> EntryEditorModel? {
        unlock.entryDraft(id).map { EntryEditorModel(draft: $0, unlock: unlock) }
    }

    /// The detail of an entry of the open vault; nil when locked or not found.
    /// Read from the database, after `revision`: an edit that keeps the title leaves the outline equal, and the
    /// detail must still show (and copy) the edited values. Read over the whole tree (`firstEntry`), as the outline
    /// lists it: also an entry below a group whose UUID repeats (review of #211).
    func entryDetail(_ id: UUID) -> EntryDetail? {
        _ = unlock.revision
        guard case .opened = unlock.phase, let entry = unlock.database?.firstEntry(id) else { return nil }
        return EntryDetail(entry)
    }

    private var isOpened: Bool {
        if case .opened = unlock.phase { return true }
        return false
    }

    /// Entry screens leave the stack (a lock, a failure, another vault): nothing of an entry stays on screen.
    private func popEntries() {
        editor = nil
        if path.contains(where: { $0 != .vault }) { path = path.filter { $0 == .vault } }
    }

    /// Call when the unlock phase changes: a vault that opened joins or updates its row.
    func unlockChanged() {
        // Locked (or failed, or another vault): an entry screen must not stay on top.
        if !isOpened { popEntries() }
        // A Face ID unlock that failed (the password changed elsewhere): the next typed password must be stored.
        if case .failed = unlock.phase { unlockedWithBiometrics = false }
        guard case .opened = unlock.phase, let url = unlock.fileURL, unlock.opens != handledOpens else { return }
        handledOpens = unlock.opens
        row = try? vaults.recordOpened(url, row: row)
        // The key file it opened with is remembered for next time; opened without one, any old one is forgotten.
        if let row { vaults.rememberKeyFile(unlock.keyFileURL, for: row) }
        biometricsAfterUnlock()
    }

    // MARK: Biometric unlock (LOT-023 part 3, docs/DECISIONS.md security.biometrics)

    /// Shows the biometric button for a vault whose password is stored and whose biometry is available now.
    private func prepareBiometrics(_ record: VaultRecord) -> Bool {
        unlockedWithBiometrics = false
        guard record.biometrics == .enabled else { return false }
        guard let kind = vaults.biometricStore.availableKind() else {
            // Enabled, but biometry is locked out or turned off now: say why there is no button (review round 2).
            unlock.biometricNotice = .unavailable
            return false
        }
        unlock.biometryKind = kind
        return true
    }

    /// Reads the vault's password behind biometrics and unlocks with it. Cancelled: the password field stays. Gone
    /// (re-enrolled, passcode removed): the vault is asked about again after its next unlock, and the screen says so.
    func unlockWithBiometrics(reason: String = String(localized: "Unlock this vault")) {
        guard let row, unlock.biometryKind != nil, unlock.phase != .opening else { return }
        let vaults = vaults
        let unlock = unlock
        let vault = unlock.fileURL
        let keyFileLookup = keyFileLookup
        biometricRead = Task {
            let result = await vaults.biometricStore.read(for: row, reason: reason)
            // The remembered key file first, or the unlock would run without it (review of #121).
            await keyFileLookup?.value
            // Another vault on screen, or already unlocking: the late answer is dropped.
            // Only on the locked (or failed) screen: a vault opened by typing meanwhile is left alone (review round 2).
            guard unlock.fileURL == vault, !Task.isCancelled else { return }
            switch unlock.phase {
            case .locked, .failed: break
            case .noFile, .opening, .opened: return
            }
            switch result {
            case .success(let password):
                unlockedWithBiometrics = true
                unlock.unlock(withStoredPassword: password)
            case .failure(.invalidated):
                unlock.biometryKind = nil
                unlock.biometricNotice = .reset
                vaults.resetBiometrics(for: row)
            case .failure(.unavailable):
                unlock.biometricNotice = .unavailable
            case .failure(.cancelled):
                break // the user chose the password field
            }
        }
    }

    /// After an unlock: offer biometric unlock the first time, keep a stored password in step with a typed one.
    private func biometricsAfterUnlock() {
        let candidate = unlock.takeBiometricCandidate()
        defer { unlockedWithBiometrics = false }
        guard let row, let candidate, let record = vaults.library.records.first(where: { $0.id == row }) else { return }
        switch record.biometrics {
        case .enabled:
            // A typed password that opened it replaces the stored one (changed on another device).
            if !unlockedWithBiometrics { _ = vaults.enableBiometrics(candidate, for: row) }
        case .declined:
            break
        case nil:
            guard let kind = vaults.biometricStore.availableKind() else { return }
            offeredPassword = candidate
            biometricOffer = BiometricOffer(row: row, kind: kind)
        }
    }

    /// "Use Face ID": the password goes behind biometrics.
    func acceptBiometricOffer() {
        guard let offer = biometricOffer, let password = offeredPassword else { return }
        _ = vaults.enableBiometrics(password, for: offer.row)
        biometricOffer = nil
        offeredPassword = nil
    }

    /// "Not Now": nothing stored; the user can opt in later from My Vaults.
    func declineBiometricOffer() {
        guard let offer = biometricOffer else { return }
        vaults.declineBiometrics(for: offer.row)
        biometricOffer = nil
        offeredPassword = nil
    }

    /// Leaving a vault locks it: the unlocked state must not outlive its screen.
    private func leave() {
        biometricRead?.cancel()
        // An unanswered offer stores nothing (the password is dropped); it is asked again next time.
        biometricOffer = nil
        offeredPassword = nil
        editor = nil
        unlock.lock()
        row = nil
    }
}
