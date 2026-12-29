// SPDX-License-Identifier: MPL-2.0
import Foundation
import Observation

/// The sessions of the app's windows, one each, so that a vault is never open in two of them (docs/DECISIONS.md
/// ui.one_vault_per_window). On iPad each window can have its own vault.
@MainActor
@Observable
final class OpenVaults {
    static let shared = OpenVaults()

    private struct Member { weak var session: VaultSession? }
    private var members: [Member] = []

    func join(_ session: VaultSession) {
        members.removeAll { $0.session == nil }
        members.append(Member(session: session))
    }

    /// The other window that has this vault open, or is opening it: by its row, or by its file.
    func holder(row: VaultRecord.ID?, file: URL?, besides session: VaultSession) -> VaultSession? {
        members.lazy.compactMap(\.session).first { $0 !== session && $0.holds(row: row, file: file) }
    }
}

/// What belongs to one window, beside its vault.
@MainActor
@Observable
final class SessionWindow {
    /// The vault asked for is open in another window: said, with the way there.
    struct Elsewhere {
        let name: String
        let show: @MainActor () -> Void
    }

    let all: OpenVaults
    var elsewhere: Elsewhere?
    /// "Remove" was asked for a vault that has backups: the question is up.
    var removal: VaultRemoval?
    /// Brings this window to the front; from its scene.
    @ObservationIgnored var show: @MainActor () -> Void = {}

    init(all: OpenVaults) {
        self.all = all
    }
}

extension VaultSession {
    /// This window has the vault open, or is opening it. A locked vault is not: another window may take it.
    func holds(row: VaultRecord.ID?, file: URL?) -> Bool {
        switch unlock.phase {
        case .opened, .opening: break
        case .noFile, .locked, .failed: return false
        }
        if let row, openRow?.id == row { return true }
        guard let file, let open = unlock.fileURL else { return false }
        return open.standardizedFileURL.path(percentEncoded: false) == file.standardizedFileURL.path(percentEncoded: false)
    }

    /// The guard of every route that would open, move or remove a vault: open in another window, it is said, and the caller
    /// stops.
    func refusedForOtherWindow(row: VaultRecord.ID?, file: URL?) -> Bool {
        guard let other = window.all.holder(row: row, file: file, besides: self) else { return false }
        let name = other.openRow?.name ?? other.unlock.fileURL?.lastPathComponent ?? ""
        window.elsewhere = .init(name: name) { [weak other] in other?.window.show() }
        return true
    }

    /// Whether the row says that another window has it open.
    func isOpenElsewhere(_ id: VaultRecord.ID) -> Bool {
        window.all.holder(row: id, file: nil, besides: self) != nil
    }

    /// "Choose Key File…" on the unlock screen: pick the key file for the vault being unlocked.
    func chooseKeyFile() {
        // The unlock screen stays visible around the picker on iPad (#318).
        unlock.reveal.hideAll()
        importTarget = .keyFile
        isImporting = true
    }
}
