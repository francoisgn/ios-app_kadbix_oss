// SPDX-License-Identifier: MPL-2.0
import Foundation
import Observation
import SwiftUI

/// The app's navigation between "My Vaults" and a vault (docs/DECISIONS.md ui.home), kept out of the views so it is
/// tested: which row an open updates (reopen, "Locate…"), the picker, and locking when the user leaves a vault.
@MainActor
@Observable
final class VaultSession {
    enum Route: Hashable { case vault }

    let vaults: VaultsModel
    let unlock: UnlockModel
    var path: [Route] = [] {
        didSet { if path.isEmpty { leave() } }
    }
    var isImporting = false
    /// What the file picker is choosing.
    enum ImportTarget: Equatable { case vault, keyFile }
    private(set) var importTarget = ImportTarget.vault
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

    init(vaults: VaultsModel, unlock: UnlockModel) {
        self.vaults = vaults
        self.unlock = unlock
    }

    /// The scene changed phase: the vault locks when the auto-lock policy says so.
    func scenePhaseChanged(_ phase: ScenePhase, at now: ContinuousClock.Instant = .now) {
        if autoLock.handle(phase, at: now) { lockOpenVault() }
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
        case .notFound:
            locate(record)
        case .timedOut:
            break // shown on the row; the user can retry or Locate…
        }
    }

    /// Call when the unlock phase changes: a vault that opened joins or updates its row.
    func unlockChanged() {
        guard case .opened = unlock.phase, let url = unlock.fileURL else { return }
        row = try? vaults.recordOpened(url, row: row)
        // The key file it opened with is remembered for next time; opened without one, any old one is forgotten.
        if let row { vaults.rememberKeyFile(unlock.keyFileURL, for: row) }
    }

    /// Leaving a vault locks it: the unlocked state must not outlive its screen.
    private func leave() {
        unlock.lock()
        row = nil
    }
}
