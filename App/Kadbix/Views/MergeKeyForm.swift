// SPDX-License-Identifier: MPL-2.0
import SwiftUI
import UniformTypeIdentifiers

/// The file has another key than the open vault: the fields of the unlock screen, for that file (LOT-042, #41).
struct MergeKeyForm: View {
    @Bindable var flow: MergeFlow
    /// Why the last key did not work.
    let error: DatabaseOpenError?
    /// The only picker of this sheet: RootView's is under it.
    @State private var isPicking = false
    @FocusState private var passwordFocused: Bool

    var body: some View {
        Form {
            Section { Text(MergeMessage.locked) }
            if let error {
                Section {
                    Label {
                        Text(error.message)
                    } icon: {
                        Image(systemName: KadbixSymbol.warning.name)
                    }
                    .foregroundStyle(.red)
                }
            }
            Section {
                SecureField("Password", text: $flow.password)
                    .textContentType(.password)
                    .focused($passwordFocused)
                    .onSubmit(flow.unlockFile)
            } footer: {
                Text("Leave it empty if the file has none.")
            }
            Section {
                if let keyFile = flow.keyFile {
                    LabeledContent("Key File") {
                        Text(verbatim: keyFile.lastPathComponent).lineLimit(1).truncationMode(.middle)
                    }
                    Button("Remove Key File", systemImage: KadbixSymbol.remove.name, role: .destructive) { flow.setKeyFile(nil) }
                } else {
                    // Plain text colour: the yellow tint is never text on a light background (brand.colors).
                    Button("Choose Key File…", systemImage: KadbixSymbol.keyFile.name) { isPicking = true }
                        .foregroundStyle(.primary)
                }
            } footer: {
                Text("Only if this file uses one.")
            }
            Section {
                Button(action: flow.unlockFile) { Text("Unlock").frame(maxWidth: .infinity) }
                    .kadbixPrimaryAction()
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
            }
        }
        .fileImporter(isPresented: $isPicking, allowedContentTypes: [.item]) { result in
            if case .success(let url) = result { flow.setKeyFile(url) }
        }
        .onAppear { passwordFocused = true }
    }
}
