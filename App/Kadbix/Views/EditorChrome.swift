// SPDX-License-Identifier: MPL-2.0
import SwiftUI

/// What the entry and group editors share (LOT-040, docs/DECISIONS.md `entry.edit_entry_point`): Cancel and Done in
/// the navigation bar, as in Apple Contacts and Passwords; Done enabled only when the editor can save; Cancel with
/// changes asks first (a confirmation dialog); an editor in a sheet is not swiped away with changes; a refused Done
/// is explained in an alert. Shared view (ADR 0008).
struct EditorChrome: ViewModifier {
    let canSave: Bool
    let confirmsCancel: Bool
    @Binding var notice: EditorNotice?
    /// Done: true when the editor may close.
    let save: () -> Bool
    let close: () -> Void

    @State private var confirmingCancel = false

    func body(content: Content) -> some View {
        content
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        if confirmsCancel { confirmingCancel = true } else { close() }
                    }
                    .confirmationDialog(
                        Text("Discard your changes?"), isPresented: $confirmingCancel, titleVisibility: .visible
                    ) {
                        Button("Discard Changes", role: .destructive) { close() }
                        Button("Keep Editing", role: .cancel) {}
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        if save() { close() }
                    }
                    .disabled(!canSave)
                }
            }
            .interactiveDismissDisabled(confirmsCancel)
            .alert(
                Text(Self.title(notice ?? .notSaved)),
                isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } }),
                presenting: notice
            ) { shown in
                Button("OK") {
                    notice = nil
                    if shown.closesEditor { close() }
                }
            } message: { shown in
                Text(Self.message(shown))
            }
    }

    static func title(_ notice: EditorNotice) -> LocalizedStringKey {
        switch notice {
        case .changedElsewhere: "Changed Elsewhere"
        case .gone: "No Longer Available"
        case .inRecycleBin: "In the Recycle Bin"
        case .notSaved: "Not Saved"
        }
    }

    static func message(_ notice: EditorNotice) -> LocalizedStringKey {
        switch notice {
        case .changedElsewhere: "It changed while you were editing. You now see the latest version; your changes were not applied."
        case .gone: "It is no longer in the vault, or its group is not. Nothing was changed."
        case .inRecycleBin: "The entry, or the group it goes to, is in the recycle bin. Nothing was changed."
        case .notSaved: "The change could not be applied. Nothing was changed."
        }
    }
}

extension View {
    /// Cancel and Done for an editor (`EditorChrome`).
    func editorChrome(
        canSave: Bool, confirmsCancel: Bool, notice: Binding<EditorNotice?>, save: @escaping () -> Bool,
        close: @escaping () -> Void
    ) -> some View {
        modifier(EditorChrome(canSave: canSave, confirmsCancel: confirmsCancel, notice: notice, save: save, close: close))
    }
}
