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
        isImporting = true
    }

    /// "Locate…": pick the file a row should now point to.
    func locate(_ record: VaultRecord) {
        generation += 1
        locating = record.id
        isImporting = true
    }

    /// The picker returned a file.
    func picked(_ url: URL) {
        generation += 1
        row = locating
        locating = nil
        unlock.choose(url)
        path = [.vault]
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
    }

    /// Leaving a vault locks it: the unlocked state must not outlive its screen.
    private func leave() {
        unlock.lock()
        row = nil
    }
}
