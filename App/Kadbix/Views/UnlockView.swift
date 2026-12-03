// SPDX-License-Identifier: MPL-2.0
import SwiftUI

/// Password entry for the chosen file, with the reason of the last failure.
struct UnlockView: View {
    @Bindable var model: UnlockModel
    @FocusState private var passwordFocused: Bool

    var body: some View {
        Form {
            Section {
                SecureField("Password", text: $model.password)
                    .textContentType(.password)
                    .focused($passwordFocused)
                    .onSubmit { model.unlock() }
                    .disabled(model.phase == .opening)
            } header: {
                Text(model.fileURL?.lastPathComponent ?? "")
            } footer: {
                if case .failed(let error) = model.phase {
                    Label(error.message, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                }
            }
            Section {
                Button {
                    model.unlock()
                } label: {
                    if model.phase == .opening {
                        ProgressView().frame(maxWidth: .infinity)
                    } else {
                        Text("Unlock").frame(maxWidth: .infinity)
                    }
                }
                .buttonStyle(.glassProminent)
                .disabled(model.phase == .opening)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
                if model.phase == .opening {
                    // A large KDF can take seconds: the user can stop it (the engine checks cancellation).
                    Button("Cancel", role: .cancel) { model.lock() }
                        .frame(maxWidth: .infinity)
                        .listRowBackground(Color.clear)
                }
            }
        }
        .onAppear { passwordFocused = true }
    }
}

extension DatabaseOpenError {
    /// What the user is told.
    var message: LocalizedStringKey {
        switch self {
        case .wrongPassword: "Wrong password, or the file was altered."
        case .notADatabase: "This file is not a KeePass database."
        case .unsupported: "This database uses a format this version cannot read yet."
        case .kdfMemoryAboveLimit: "This database needs more memory to unlock than this device allows."
        case .cancelled: "Unlock cancelled."
        case .damaged: "This database is damaged."
        case .unreadable: "The file cannot be read. Check that it is downloaded and try again."
        case .tooLarge: "This database is larger than this device can open."
        }
    }
}
