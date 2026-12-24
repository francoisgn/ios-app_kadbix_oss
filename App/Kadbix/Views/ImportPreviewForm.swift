// SPDX-License-Identifier: MPL-2.0
import KDBXKit
import SwiftUI

/// What the file would bring, and where it goes (docs/DECISIONS.md import.destination).
struct ImportPreviewForm: View {
    @Bindable var flow: ImportFlow
    let preview: ImportPreview

    var body: some View {
        Form {
            Section {
                LabeledContent("Entries to import", value: preview.entries.formatted())
                LabeledContent("Groups", value: preview.groups.formatted())
                LabeledContent("Already in this vault", value: preview.conflicts.formatted())
                LabeledContent("In the file’s recycle bin", value: preview.recycleBinEntries.formatted())
            } header: {
                Text(verbatim: flow.file.lastPathComponent).textCase(nil)
            } footer: {
                VStack(alignment: .leading, spacing: 8) {
                    if preview.entries == 0 { Text("There is no entry to import in this file.") }
                    if preview.conflicts > 0 {
                        Text("Entries already in this vault are not changed: the imported ones are added next to them.")
                    }
                    if preview.recycleBinEntries > 0 { Text("Entries in the file’s recycle bin are not imported.") }
                }
            }
            if preview.entries > 0 {
                destination
                Section {
                    Button(action: flow.start) { Text("Import").frame(maxWidth: .infinity) }
                        .kadbixPrimaryAction()
                        .disabled(!flow.canImport)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                }
            }
        }
    }

    @ViewBuilder private var destination: some View {
        Section {
            // Inline: a menu's value is cut at the largest text sizes (Mac check of #199). The check mark takes the controls'
            // tint, never the brand yellow on a white row.
            Picker("Destination", selection: $flow.place) {
                ForEach(ImportFlow.Place.allCases, id: \.self) { Text(ImportMessage.place($0)) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
            .kadbixControlTint()
        } header: {
            Text("Destination")
        } footer: {
            Text(ImportMessage.explanation(flow.place))
        }
        if flow.place == .newGroup {
            Section {
                // On several lines: at the largest text sizes one line shows a few letters only.
                TextField("Name", text: $flow.groupName, axis: .vertical)
                    // Return adds a line there; a group's name has one.
                    .onChange(of: flow.groupName) { _, name in
                        if name.contains(where: \.isNewline) { flow.groupName = name.filter { !$0.isNewline } }
                    }
            } header: {
                Text("Name of the New Group")
            } footer: {
                if !flow.isNameValid { Text("Type a name that is not blank and has no control character.") }
            }
        }
    }
}
