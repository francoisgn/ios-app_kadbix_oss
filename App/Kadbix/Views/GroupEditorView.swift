// SPDX-License-Identifier: MPL-2.0
import KDBXKit
import SwiftUI

/// The group editor (LOT-040 part 2): name, notes and tags, in a sheet; Cancel and Done from `EditorChrome`.
/// Shared view (ADR 0008).
struct GroupEditorView: View {
    @Bindable var model: GroupEditorModel
    let close: () -> Void

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $model.name)
                issue(.name)
            } header: {
                Text("Name")
            } footer: {
                if model.isTopGroup { Text("The top group holds every other group. Its name is not the title of the vault.") }
            }
            Section {
                TextField("Notes", text: $model.notes, axis: .vertical)
                    .lineLimit(3...)
                issue(.notes)
            } header: {
                Text("Notes")
            }
            Section {
                TextField("Tags", text: $model.tagsText)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                issue(.tags)
            } header: {
                Text("Tags")
            } footer: {
                Text("Separate tags with commas.")
            }
        }
        .navigationTitle(model.isTopGroup ? "Top group" : "Edit Group")
        #if os(iOS)
        // The French titles do not fit as large ones at the largest text sizes.
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .editorChrome(
            canSave: model.canSave, confirmsCancel: model.confirmsCancel, notice: $model.notice,
            save: { model.save() }, close: { model.closed(); close() })
    }

    /// Under a field holding a character the file cannot store (#212): the text says it, the colour only adds to it.
    @ViewBuilder private func issue(_ field: GroupTextField) -> some View {
        if model.unwritableFields.contains(field) {
            Label {
                Text("This text holds a character the file cannot store.")
            } icon: {
                Image(systemName: KadbixSymbol.warning.name)
            }
            .font(.footnote)
            .foregroundStyle(.red)
        }
    }
}
