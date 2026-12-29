// SPDX-License-Identifier: MPL-2.0
import SwiftUI

/// Asks before a vault that has backups leaves My Vaults, for they are deleted with it (docs/DECISIONS.md
/// storage.backups_follow_row).
struct VaultRemovalAlert: ViewModifier {
    @Bindable var window: SessionWindow
    let remove: (VaultRecord.ID) -> Void

    func body(content: Content) -> some View {
        content.alert(
            Text("Remove “\(window.removal?.name ?? "")” from the list?"),
            isPresented: Binding(get: { window.removal != nil }, set: { if !$0 { window.removal = nil } }),
            presenting: window.removal
        ) { removal in
            Button("Remove and Delete Backups", role: .destructive) { remove(removal.id) }
            Button("Cancel", role: .cancel) {}
        } message: { removal in
            Text(verbatim: Self.message(removal).map { String(localized: $0) }.joined(separator: " "))
        }
    }

    static func message(_ removal: VaultRemoval) -> [LocalizedStringResource] {
        var said: [LocalizedStringResource] = if let backups = removal.backups {
            ["The backups that Kadbix keeps of this vault are deleted too: \(backups.formatted()). The vault’s own file is not touched."]
        } else {
            ["The backups that Kadbix keeps of this vault are deleted too. The vault’s own file is not touched."]
        }
        if removal.isFileMissing {
            said.append("Kadbix did not find that file: these backups may be all that is left of the vault.")
        }
        return said
    }
}
