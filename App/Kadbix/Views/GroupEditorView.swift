// SPDX-License-Identifier: MPL-2.0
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
            } header: {
                Text("Name")
            }
            Section {
                TextField("Notes", text: $model.notes, axis: .vertical)
                    .lineLimit(3...)
            } header: {
                Text("Notes")
            }
            Section {
                TextField("Tags", text: $model.tagsText)
                    .autocorrectionDisabled()
            } header: {
                Text("Tags")
            } footer: {
                Text("Separate tags with commas.")
            }
        }
        .navigationTitle("Edit Group")
        .editorChrome(
            canSave: model.canSave, confirmsCancel: model.confirmsCancel, notice: $model.notice,
            save: { model.save() }, close: close)
    }
}
