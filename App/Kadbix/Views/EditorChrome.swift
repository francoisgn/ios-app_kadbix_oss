// SPDX-License-Identifier: MPL-2.0
import SwiftUI

/// What the "In the Recycle Bin" alert offers.
struct EditorRecovery {
    let title: LocalizedStringKey
    /// True when the editor may close.
    let action: () -> Bool
}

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
    /// The way out of `.inRecycleBin` (#213).
    var recovery: EditorRecovery?

    @State private var confirmingCancel = false
    /// The notice the alert shows, kept while the alert goes away: its title does not change under the user's eyes
    /// when `notice` is cleared (review of #211).
    @State private var shown: EditorNotice?
    /// The way out was chosen; it starts once the alert is gone. Started from the alert's button, a new notice would be taken
    /// for the one just read, cleared with it and never shown (review of #298).
    @State private var recovering = false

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
            .onChange(of: notice, initial: true) { if let notice { shown = notice } }
            .alert(
                Text(Self.title(notice ?? shown ?? .notSaved)),
                isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } }),
                presenting: notice
            ) { presented in
                if presented == .inRecycleBin, let recovery {
                    Button(recovery.title) {
                        notice = nil
                        recovering = true
                    }
                    Button("Keep Editing", role: .cancel) { notice = nil }
                } else {
                    Button("OK") {
                        notice = nil
                        if presented.closesEditor { close() }
                    }
                }
            } message: { presented in
                Text(Self.message(presented))
            }
            .task(id: recovering) {
                guard recovering, let recovery else { return }
                await AlertsOnScreen.gone()
                guard !Task.isCancelled else { return }
                recovering = false
                if recovery.action() { close() }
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
        recovery: EditorRecovery? = nil, close: @escaping () -> Void
    ) -> some View {
        modifier(EditorChrome(
            canSave: canSave, confirmsCancel: confirmsCancel, notice: notice, save: save, close: close, recovery: recovery))
    }
}
