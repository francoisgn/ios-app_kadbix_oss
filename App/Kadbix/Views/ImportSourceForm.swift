// SPDX-License-Identifier: MPL-2.0
import SwiftUI
import UniformTypeIdentifiers

/// The file to import from and what unlocks it: the fields of the unlock screen, for a file that is only read (#252).
struct ImportSourceForm: View {
    @Bindable var flow: ImportFlow
    /// What the picker is choosing; kept after it closes, since its answer comes then.
    @State private var picks = Pick.file
    @State private var isPicking = false
    @FocusState private var passwordFocused: Bool

    private enum Pick { case file, keyFile }
    private var isOpening: Bool { flow.step == .opening }

    var body: some View {
        Form {
            Section {
                LabeledContent("File") {
                    Text(verbatim: flow.file.lastPathComponent).lineLimit(2).truncationMode(.middle)
                }
                // Plain text colour: the yellow tint is never text on a light background (brand.colors).
                Button("Choose Another File…", systemImage: KadbixSymbol.openVault.name) { pick(.file) }
                    .foregroundStyle(.primary)
            } footer: {
                if flow.problem == nil { Text("Kadbix only reads this file. It is not added to My Vaults.") }
            }
            .disabled(isOpening)
            if let problem = flow.problem {
                Section {
                    Label {
                        Text(ImportMessage.problem(problem))
                    } icon: {
                        Image(systemName: KadbixSymbol.warning.name)
                    }
                    .foregroundStyle(problem == .closedOnLeaving ? Color.primary : .red)
                }
            }
            if flow.problem != .openVault {
                credentials
                unlock
            }
        }
        .fileImporter(isPresented: $isPicking, allowedContentTypes: picks == .file ? ImportModel.fileTypes : [.item]) { result in
            guard case .success(let url) = result else { return }
            switch picks {
            case .file: flow.choose(url)
            case .keyFile: flow.setKeyFile(url)
            }
        }
        .onAppear { passwordFocused = true }
    }

    @ViewBuilder private var credentials: some View {
        Section {
            SecureField("Password", text: $flow.password)
                .textContentType(.password)
                .focused($passwordFocused)
                .onSubmit(flow.open)
        } footer: {
            Text("The password of this file, not of the open vault. Leave it empty if the file has none.")
        }
        .disabled(isOpening)
        Section {
            if let keyFile = flow.keyFile {
                LabeledContent("Key File") {
                    Text(verbatim: keyFile.lastPathComponent).lineLimit(1).truncationMode(.middle)
                }
                Button("Remove Key File", systemImage: KadbixSymbol.remove.name, role: .destructive) { flow.setKeyFile(nil) }
            } else {
                Button("Choose Key File…", systemImage: KadbixSymbol.keyFile.name) { pick(.keyFile) }
                    .foregroundStyle(.primary)
            }
        } footer: {
            Text("Only if this file uses one.")
        }
        .disabled(isOpening)
    }

    private var unlock: some View {
        Section {
            Button(action: flow.open) {
                if isOpening {
                    ProgressView().frame(maxWidth: .infinity)
                } else {
                    Text("Unlock").frame(maxWidth: .infinity)
                }
            }
            .kadbixPrimaryAction()
            .disabled(!flow.canOpen)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
            if isOpening {
                Button("Stop", action: flow.cancelOpening)
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
            }
        }
    }

    private func pick(_ target: Pick) {
        picks = target
        isPicking = true
    }
}
