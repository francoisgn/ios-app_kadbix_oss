// SPDX-License-Identifier: MPL-2.0
import KDBXKit
import SwiftUI

/// Password entry for the chosen file, with the reason of the last failure.
struct UnlockView: View {
    @Bindable var model: UnlockModel
    /// Opens the file picker for the key file (one picker for the app, in RootView).
    let chooseKeyFile: () -> Void
    /// Reads the password behind Face ID / Touch ID (shown when the vault has biometric unlock).
    var unlockWithBiometrics: () -> Void = {}
    @Environment(\.scenePhase) private var scenePhase
    /// The save of the locked vault takes long: "Stop Saving" shows, or a provider that does not answer would keep the vault
    /// closed. A stop loses the changes here, so it comes later than in the open vault: not for a slow key derivation, but
    /// after the time in which a provider is said not to answer.
    @State private var takesLong = false
    @FocusState private var passwordFocused: Bool

    var body: some View {
        Form {
            Section {
                UnlockPasswordField(model: model)
                    .focused($passwordFocused)
                    .onSubmit { model.unlock() }
                    .disabled(model.phase == .opening)
            } header: {
                Text(model.fileURL?.lastPathComponent ?? "")
            } footer: {
                if case .failed(let error) = model.phase {
                    Label {
                        Text(error.message)
                    } icon: {
                        Image(systemName: KadbixSymbol.warning.name)
                    }
                    .foregroundStyle(.red)
                }
            }
            if let kind = model.biometryKind {
                Section {
                    // Plain text colour: the yellow tint is never text on a light background (brand.colors).
                    Button(String(localized: "Unlock with \(kind.name)"), systemImage: KadbixSymbol.biometry(kind).name,
                           action: unlockWithBiometrics)
                        .foregroundStyle(.primary)
                        .disabled(model.phase == .opening)
                }
            }
            if let notice = model.biometricNotice {
                Section {
                    switch notice {
                    case .reset:
                        Text("Biometric unlock was reset on this device. Unlock with the password; it will be offered again.")
                            .font(.footnote)
                    case .unavailable:
                        Text("Biometric unlock is not available right now (locked out or turned off). Use the password.")
                            .font(.footnote)
                    }
                }
            }
            if let save = model.lateSave {
                // The vault locked while it was being saved; a save that did not land is an alert (SaveFailureAlert).
                Section {
                    switch save {
                    case .saving:
                        Text("Your changes are still being saved.").font(.footnote)
                        if takesLong {
                            // Plain text colour: the yellow tint is never text on a light background (brand.colors).
                            Button("Stop Saving", action: model.stopSaving).foregroundStyle(.primary)
                                .disabled(!model.canStopSaving)
                        }
                    case .saved: Text("Your changes were saved.").font(.footnote)
                    }
                } footer: {
                    if save == .saving && takesLong {
                        Text("If you stop, these changes are lost: the vault is locked.")
                    }
                }
                .takesLong(save == .saving, after: VaultProbe.timeout, $takesLong)
                // Said once somebody can read it: not behind the cover.
                .onChange(of: scenePhase == .active && save == .saved, initial: true) { _, isRead in
                    if isRead { model.lateSaveShown() }
                }
            }
            if model.draftLost {
                Section {
                    Text("An entry or a group was being edited when the vault locked. What you had not confirmed with Done was not kept.")
                        .font(.footnote)
                }
            }
            Section {
                if let keyFile = model.keyFileURL {
                    LabeledContent("Key File") {
                        Text(verbatim: keyFile.lastPathComponent).lineLimit(1).truncationMode(.middle)
                    }
                    Button("Remove Key File", systemImage: KadbixSymbol.remove.name, role: .destructive) {
                        model.setKeyFile(nil)
                    }
                } else {
                    // Plain text colour: the yellow tint is never text on a light background (brand.colors).
                    Button("Choose Key File…", systemImage: KadbixSymbol.keyFile.name, action: chooseKeyFile)
                        .foregroundStyle(.primary)
                }
            } footer: {
                if model.rememberedKeyFileMissing {
                    Text("The key file used last time was not found. Choose it again if this vault needs it.")
                } else {
                    Text("Only if this vault uses one. Kadbix remembers where the key file is, never its content.")
                }
            }
            .disabled(model.phase == .opening)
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
                .kadbixPrimaryAction()
                .disabled(model.phase == .opening)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
                if model.phase == .opening {
                    // A large KDF can take seconds: the user can stop it (the engine checks cancellation).
                    // Plain text colour: the yellow tint is never text on a light background (brand.colors).
                    Button("Cancel", role: .cancel) { model.lock() }
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity)
                        .listRowBackground(Color.clear)
                }
            }
        }
        // On the form, not on the row: a row scrolled away at a large text size is not the screen going. The 30 s are not
        // extended while typing: hiding takes nothing from the field, so nothing is spared.
        .revealLifetime($model.reveal)
        .onAppear { passwordFocused = true }
    }
}

/// The master password, with an eye button that shows what was typed (#318). The text appears under the field, which
/// stays a secure field: swapped for a plain one, as in the entry editor, it would lose the keyboard and the cursor, and
/// iOS would open the password to autocorrection, dictation and third-party keyboards.
struct UnlockPasswordField: View {
    @Bindable var model: UnlockModel

    /// The typed text while it is shown.
    struct Shown: Equatable {
        /// With word joiners, or a line that ends inside a word shows a hyphen nobody typed (seen at the largest text
        /// size).
        let drawn: String
        /// What VoiceOver reads: the text itself.
        let spoken: String
    }

    /// Nil while hidden, or when nothing is typed.
    var shown: Shown? {
        guard model.reveal.isShown(.password), !model.password.isEmpty else { return nil }
        return Shown(drawn: GeneratorLayout.withoutLineBreaks(model.password), spoken: model.password)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                SecureField("Password", text: $model.password)
                    .textContentType(.password)
                RevealButton(shown: model.reveal.isShown(.password), name: Text("Password")) { model.toggleReveal() }
            }
            if let shown {
                // Spelled out and named, as the generated password is.
                Text(verbatim: shown.drawn)
                    .privacySensitive()
                    .speechSpellsOutCharacters()
                    .accessibilityLabel(Text("Password"))
                    .accessibilityValue(Text(verbatim: shown.spoken))
                    .font(.body.monospaced())
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

extension DatabaseOpenError {
    /// What the user is told.
    var message: LocalizedStringResource {
        switch self {
        case .wrongPassword: "Wrong password or key file, or the file was altered."
        case .notADatabase: "This file is not a KeePass database."
        case .unsupported: "This vault uses a format this version cannot read yet."
        case .kdfMemoryAboveLimit: "This vault needs more memory to unlock than this device allows."
        case .cancelled: "Unlock cancelled."
        case .damaged: "This vault is damaged."
        case .unreadable: "The file cannot be read. Check that it is downloaded and try again."
        // Also a content too large once decompressed, or an XML structure over the engine's limits: the words say what
        // the limit is, not that this file is above it.
        case .tooLarge:
            """
            This vault is too large for Kadbix to open. The limit is \(DatabaseOpener.maximumFileBytes >> 20) MiB, for the \
            file and for its content once decompressed.
            """
        case .keyFileUnreadable: "The key file cannot be read. Check that it is downloaded and try again."
        case .keyFileInvalid: "This file is not a valid key file, or it is damaged."
        }
    }
}
