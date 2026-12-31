// SPDX-License-Identifier: MPL-2.0
import Accessibility
import Foundation
import Observation
import SwiftUI

/// The app's navigation between "My Vaults" and a vault (docs/DECISIONS.md ui.home), kept out of the views so it is
/// tested: which row an open updates (reopen, "Locate…"), the picker, and what leaving a vault does: it stays unlocked
/// on its row until Lock, auto-lock or another vault (docs/DECISIONS.md ui.vault_back).
@MainActor
@Observable
final class VaultSession {
    let vaults: VaultsModel
    let unlock: UnlockModel
    /// Restore, Move (#213) and Delete (#299), for the vault's screens.
    let places: PlacesModel
    /// Import into the open vault (#252, `VaultSession+Import.swift`).
    let imports: ImportModel
    /// The merge screen (#41, `VaultSession+Merge.swift`).
    let merges: MergeModel
    /// The search field of the vault's screen (LOT-024).
    let search: SearchModel
    var path: [Route] = [] {
        didSet { if path.isEmpty { left() } }
    }
    var isImporting = false { didSet { if isImporting { imports.ownsPicker = false } } }
    /// The rows being opened: their bookmarks still resolve, and My Vaults is on screen until then.
    private(set) var opening = 0
    /// What the file picker is choosing.
    enum ImportTarget: Equatable { case vault, keyFile }
    private(set) var importTarget = ImportTarget.vault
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
    var locating: VaultRecord.ID?
    /// Bumped by every user action: an open still resolving its bookmark when a newer action came is dropped.
    var generation = 0
    /// When the open vault locks by itself (LOT-023).
    private let autoLock = AutoLock()
    /// The last open of `unlock` handled by `unlockChanged`: an edit changes the phase too, and is not a new open.
    private var handledOpens = 0

    /// "Lock and discard your unsaved changes?" is up.
    var confirmingLock = false
    /// The alert that says why the vault cannot be left is up.
    var leaveRefused = false
    /// What that alert says.
    var leaveRefusal = LeaveRefusal.unsaved
    /// Names the navigation stack on screen. A refused pop changes it, so SwiftUI builds a new stack from `path`: the old
    /// one is still in the pop, where UIKit drops the update that would push the vault again (iOS 26.5: "the navigation
    /// stack will not be updated") and the screen would stay on My Vaults for good (review of #275).
    private(set) var stackID = 0

    /// The sheet that creates a vault, while it is up (LOT-043).
    var creation: CreateVaultModel?
    /// The vault it created, opened once the sheet is gone: a vault that opens can show an alert, which SwiftUI would drop
    /// under a sheet.
    @ObservationIgnored var created: CreateVaultModel.Created?
    /// Makes the file of a new vault (tests: with a light key derivation).
    @ObservationIgnored var prepareNewVault: CreateVaultModel.Preparer = CreateVaultModel.prepareFile
    @ObservationIgnored var unlisted: [Unlisted] = []
    /// Listing them (tests await it).
    @ObservationIgnored var listing: Task<Void, Never>?

    /// The sheet's editor; dropped when the vault locks, so no editor outlives it.
    var editor: Editor?

    /// The save started by the last lock that was not the user's, if it had something to save (tests await it).
    @ObservationIgnored var lockSave: Task<UnlockModel.SaveOutcome, Never>?
    /// The same for the last time the app left the screen.
    @ObservationIgnored var leavingSave: Task<UnlockModel.SaveOutcome, Never>?

    /// What VoiceOver is told (tests listen).
    @ObservationIgnored var announce: @MainActor (String) -> Void = { AccessibilityNotification.Announcement($0).post() }

    init(vaults: VaultsModel, unlock: UnlockModel, journal: SaveJournal? = nil) {
        self.vaults = vaults
        self.unlock = unlock
        places = PlacesModel(unlock: unlock)
        imports = ImportModel(unlock: unlock)
        merges = MergeModel(unlock: unlock)
        search = SearchModel(unlock: unlock)
        vaults.journal = journal
        unlock.journal = journal
        unlock.rowOnScreen = { [weak self] in self?.openRow?.id }
        unlock.locate = { [weak self] in await self?.currentFile() }
        places.announce = { [weak self] in self?.announce($0) }
        places.isShown = { [weak self] in self?.path.isEmpty == false }
        search.isShown = { [weak self] in self?.isOpened == true && self?.path.isEmpty == false }
        places.deleted = { [weak self] in self?.leaveDeleted($0) }
        connectImports()
    }

    /// The scene changed phase: the vault locks when the auto-lock policy says so.
    func scenePhaseChanged(_ phase: ScenePhase, at now: ContinuousClock.Instant = .now) {
        // The delay is chosen when the app leaves, from the vault open then (#32): only the first background counts.
        let isLeaving = phase == .background && autoLock.leftAt == nil
        if isLeaving {
            autoLock.delay = AutoLock.delay(canReopenWithBiometrics: canReopenWithBiometrics)
        }
        if autoLock.handle(phase, at: now) { lockByItself() }
        // The open vault's file is presented only outside the background (LOT-041 part 2).
        switch phase {
        case .background:
            leaveCreation()
            unlock.enteredBackground()
            imports.appLeft()
            if isLeaving { saveOnLeaving() }
        case .active:
            unlock.becameActive()
            listCreated()
            tellSaveCutShort()
        default: break
        }
    }

    /// Locks whatever state the unlock screen is in: an open vault closes, an open in progress is cancelled, and a
    /// typed password that was never submitted is cleared too (review round 1).
    func lockOpenVault() {
        // An offer still up when the vault locks (auto-lock, device lock) drops its password: nothing is stored
        // (review of #121, S1). It is asked again after the next unlock.
        biometricOffer = nil
        offeredPassword = nil
        biometricRead?.cancel()
        confirmingLock = false
        leaveRefused = false
        // In the lock itself, not only through the view's onChange (review of #125).
        popEntries()
        unlock.lock()
        // Locked from My Vaults: no vault is on screen any more, and `row` names the one that is.
        if path.isEmpty { row = nil }
    }

    /// My Vaults is on screen again. An unlocked vault stays unlocked on its row; one that is locked, still opening, or
    /// that the list cannot show is locked and forgotten.
    private func left() {
        // The back button and its swipe are blocked before this; the back button's long-press menu on an entry can
        // still pop past the vault.
        if refusedForUnsavedChanges() {
            stackID += 1
            return
        }
        biometricRead?.cancel()
        // An unanswered offer stores nothing (the password is dropped); it is asked again after the next unlock.
        biometricOffer = nil
        offeredPassword = nil
        // The vault stays unlocked behind My Vaults: nothing of it is asked, said or searched there (#299, #300).
        dropWhatIsOnScreen()
        if unlockedRow == nil { lockOpenVault() }
    }

    /// "Choose Key File…" on the unlock screen: pick the key file for the vault being unlocked.
    func chooseKeyFile() {
        // The unlock screen stays visible around the picker on iPad (#318).
        unlock.reveal.hideAll()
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
        let located = locating
        locating = nil
        // "Open Vault" on the unlocked vault's own file: back to it, as from its row. "Locate…" always reopens.
        if located == nil, isUnlockedFile(url) {
            path = [.vault]
            return
        }
        if refusedForUnsavedChanges() { return }
        choose(url, row: located)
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

    /// Another vault, or the same file again: the unlocked one locks first, in the way every lock does.
    func choose(_ url: URL, row chosen: VaultRecord.ID?) {
        if isOpened { lockOpenVault() }
        row = chosen
        unlock.choose(url)
        path = [.vault]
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

    /// A row was tapped: back to the vault if it is the unlocked one, else reopen it from its bookmark, or locate it when
    /// the bookmark no longer resolves. Choosing another vault locks the unlocked one.
    func open(_ record: VaultRecord) async {
        generation += 1
        let mine = generation
        locating = nil
        if record.id == unlockedRow {
            path = [.vault]
            return
        }
        if refusedForUnsavedChanges() { return }
        // Known to be out of reach. Not asked of the unlocked vault above: it is in memory.
        if case .unreachable = vaults.reachability[record.id] { return locate(record) }
        opening += 1
        defer { opening -= 1 }
        let resolution = await vaults.resolve(record)
        // A newer action (another vault, Open Vault, Locate…) superseded this one while the bookmark resolved.
        guard mine == generation else { return }
        switch resolution {
        case .url(let url):
            // Again: an edit may have come while the bookmark resolved.
            if refusedForUnsavedChanges() { return }
            choose(url, row: record.id)
            lookUpKeyFile(record, for: url)
            // A tap on the row of a vault with biometric unlock asks for Face ID / Touch ID at once.
            if prepareBiometrics(record) { unlockWithBiometrics() }
        case .notFound:
            locate(record)
        case .timedOut:
            break // shown on the row; the user can retry or Locate…
        }
    }

    /// Entry screens leave the stack (a lock, a failure, another vault): nothing of an entry stays on screen, nor of what
    /// was searched.
    private func popEntries() {
        dropWhatIsOnScreen()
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
        // Recording saves the list, which can give the row an older id (`openRow`).
        if row != nil {
            row = openRow?.id
            listed(url)
        }
        tellSaveCutShort()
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
        guard let row = openRow?.id, unlock.biometryKind != nil, unlock.phase != .opening else { return }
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
        guard let row, let record = vaults.library.records.first(where: { $0.id == row }) else { return }
        guard let candidate else {
            // Opened without a password: a stored one, from before it was taken away, no longer opens this vault.
            if record.biometrics == .enabled { vaults.resetBiometrics(for: row) }
            return
        }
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
        _ = vaults.enableBiometrics(password, for: openRow?.id ?? offer.row)
        biometricOffer = nil
        offeredPassword = nil
    }

    /// "Not Now": nothing stored; the user can opt in later from My Vaults.
    func declineBiometricOffer() {
        guard let offer = biometricOffer else { return }
        vaults.declineBiometrics(for: openRow?.id ?? offer.row)
        biometricOffer = nil
        offeredPassword = nil
    }
}

extension VaultSession {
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
}
