// SPDX-License-Identifier: MPL-2.0
import Accessibility
import KDBXKit
import SwiftUI
import UniformTypeIdentifiers

/// The sheet that creates a vault (LOT-043, docs/lots/LOT-043-create-vault.md): name, master password, key file under
/// "Advanced", then the system's own dialog for the place. That dialog moves a file that is already encrypted and verified,
/// and it alone asks before it replaces another. Shared view (ADR 0008): iOS-only modifiers stay inside `#if os(iOS)`.
struct CreateVaultView: View {
    @Bindable var model: CreateVaultModel

    @Environment(\.dismiss) private var dismiss
    /// The same reveal as everywhere (#167): 30 s or until tapped again, hidden when the app leaves the foreground.
    @State private var reveal = RevealState<Field>()
    @FocusState private var focus: Field?
    @State private var generator: GeneratorModel?
    @State private var isChoosingKeyFile = false
    @State private var confirmingCancel = false

    enum Field: Hashable, Sendable { case name, password, confirmation }

    var body: some View {
        NavigationStack {
            Form {
                // Named in full: the engine has a `Group` too.
                SwiftUI.Group {
                    nameSection
                    passwordSection
                    advancedSection
                }
                .disabled(model.isBusy)
                actionSection
            }
            .navigationTitle("New Vault")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    // While something runs it stops that, and the sheet stays to say what happened.
                    Button("Cancel") {
                        if model.isBusy { model.stop() } else if model.hasChanges { confirmingCancel = true } else { dismiss() }
                    }
                    .confirmationDialog(
                        Text("Discard your changes?"), isPresented: $confirmingCancel, titleVisibility: .visible
                    ) {
                        Button("Discard Changes", role: .destructive) { dismiss() }
                        Button("Keep Editing", role: .cancel) {}
                    }
                }
            }
        }
        .background { fileDialogs }
        .modifier(EmptyPasswordQuestion(model: model))
        // A swipe would lose a typed password without a word.
        .interactiveDismissDisabled(model.isBusy || model.hasChanges)
        .revealLifetime($reveal, sparing: focus)
        .sheet(item: $generator) { generator in
            GeneratorView(model: generator, purpose: .use { password in
                model.use(password, bits: generator.generated.entropyBits)
            })
        }
        // The reason shows in the form, away from where VoiceOver is.
        .onChange(of: model.failure) {
            guard let failure = model.failure else { return }
            AccessibilityNotification.Announcement(String(localized: CreateVaultMessage.text(failure))).post()
        }
        .onDisappear { model.clearFields() }
    }

    /// The two file dialogs, each on a view of its own, side by side: on iOS 26.5 a file dialog below another one never shows
    /// (#252).
    @ViewBuilder private var fileDialogs: some View {
        Color.clear
            .fileImporter(isPresented: $isChoosingKeyFile, allowedContentTypes: [.item]) { result in
                if case .success(let url) = result { model.keyFileURL = url }
            }
        Color.clear
            .fileMover(isPresented: $model.isChoosingPlace, file: model.temporaryFile) { result in
                model.placed(result)
            } onCancellation: {
                model.placeCancelled()
            }
    }

    private var nameSection: some View {
        Section {
            TextField("Name", text: $model.name)
                .focused($focus, equals: .name)
        } header: {
            Text("Name")
        } footer: {
            Text("Also the name of its file.")
        }
    }

    // MARK: Password

    private var passwordSection: some View {
        Section {
            HStack {
                passwordField
                    .font(.body.monospaced())
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                RevealButton(shown: isShown, name: Text("Master Password")) {
                    reveal.toggle(.password)
                    if isShown { model.passwordShown() }
                }
                Button("Generate Password", systemImage: KadbixSymbol.generator.name) { generator = GeneratorModel() }
                    .buttonStyle(CardIconButtonStyle())
            }
            if model.needsConfirmation {
                SecureField("Repeat the Password", text: $model.confirmation)
                    .focused($focus, equals: .confirmation)
                    .font(.body.monospaced())
            }
            if let emptyPassword = model.emptyPassword {
                Label {
                    Text(CreateVaultMessage.warning(emptyPassword))
                } icon: {
                    Image(systemName: KadbixSymbol.warning.name)
                }
                .font(.footnote)
            } else if !model.password.isEmpty {
                StrengthMeter(entropyBits: model.strengthBits, isExact: model.isStrengthExact)
                if !model.isStrengthExact {
                    Text("Counted as if each character were drawn at random. Words, names and dates make it weaker.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("Master Password")
        } footer: {
            // Not under "No master password…", which it would contradict.
            if model.emptyPassword == nil { Text(CreateVaultMessage.lostPassword) }
        }
    }

    private var isShown: Bool { reveal.isShown(.password) }

    @ViewBuilder private var passwordField: some View {
        let text = Binding(get: { model.password }, set: { typed in
            model.typed(typed, shown: isShown)
            reveal.edited(.password, at: .now)
        })
        if isShown {
            TextField("Master Password", text: text)
                .autocorrectionDisabled()
                .focused($focus, equals: .password)
                .privacySensitive()
        } else {
            SecureField("Master Password", text: text)
                .focused($focus, equals: .password)
        }
    }

    // MARK: Key file

    private var advancedSection: some View {
        Section {
            DisclosureGroup("Advanced") {
                if let keyFile = model.keyFileURL {
                    LabeledContent("Key File") {
                        Text(verbatim: keyFile.lastPathComponent).lineLimit(1).truncationMode(.middle)
                    }
                    Button("Remove Key File", systemImage: KadbixSymbol.remove.name, role: .destructive) { model.keyFileURL = nil }
                } else {
                    // Plain text colour: the yellow tint is never text on a light background (brand.colors).
                    Button("Choose Key File…", systemImage: KadbixSymbol.keyFile.name) { isChoosingKeyFile = true }
                        .foregroundStyle(.primary)
                }
                Text(model.emptyPassword == .keyFileAlone ? CreateVaultMessage.lostOnlyKeyFile : CreateVaultMessage.lostKeyFile)
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Action

    private var actionSection: some View {
        Section {
            if let failure = model.failure {
                Label {
                    Text(CreateVaultMessage.text(failure))
                } icon: {
                    Image(systemName: KadbixSymbol.warning.name)
                }
                .font(.footnote)
                .foregroundStyle(.red)
            }
            Button {
                focus = nil
                model.create()
            } label: {
                Text("Choose Where to Save…").frame(maxWidth: .infinity)
            }
            .kadbixPrimaryAction()
            .disabled(!model.canCreate)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
        } footer: {
            switch model.step {
            case .encrypting: progress("Encrypting…")
            case .checking: progress("Checking the file…")
            case .editing, .choosingPlace:
                if let problem = model.problem { Text(CreateVaultMessage.hint(problem)) }
            }
        }
    }

    private func progress(_ title: LocalizedStringKey) -> some View {
        HStack(spacing: 8) {
            ProgressView().accessibilityHidden(true)
            Text(title)
        }
    }
}

/// Asked before a vault is created without a master password (owner, 2026-12-29, #42).
private struct EmptyPasswordQuestion: ViewModifier {
    @Bindable var model: CreateVaultModel
    /// SwiftUI dropped the question (`askAgain`).
    @State private var dropped = false

    func body(content: Content) -> some View {
        content
            // Not a confirmation dialog: it crashed at the largest text size (#295). An alert scrolls.
            .alert(
                Text("Create this vault without a master password?"),
                isPresented: Binding(
                    get: { model.emptyPasswordQuestion != nil }, set: { if !$0 { model.emptyPasswordQuestion = nil } }
                ).unless($dropped),
                presenting: model.emptyPasswordQuestion
            ) { asked in
                Button("Continue Without Password") { model.createWithoutPassword(asked) }
                Button("Cancel", role: .cancel) { model.emptyPasswordQuestion = nil }
            } message: { asked in
                Text(CreateVaultMessage.warning(asked))
            }
            .askAgain(while: model.emptyPasswordQuestion != nil, $dropped)
    }
}

/// What the sheet says: why it cannot go on yet, and why no vault was created.
enum CreateVaultMessage {
    static let lostPassword: LocalizedStringResource = """
        If you lose this password, nobody can open the vault: not you, not Kadbix. There is no way to recover it. \
        Keep a copy in a safe place.
        """
    static let lostKeyFile: LocalizedStringResource = """
        With a key file, the vault opens only with both the password and that exact file. Lose or change the file, \
        and nobody can open the vault.
        """
    static let lostOnlyKeyFile: LocalizedStringResource = """
        Without a master password, that exact file is all it takes to open the vault. Lose or change it, and nobody can \
        open the vault.
        """

    /// The master password is left empty: the same words in the form and in the question.
    static func warning(_ emptyPassword: CreateVaultModel.EmptyPassword) -> LocalizedStringResource {
        switch emptyPassword {
        case .opensForAnyone: "No master password: anyone who has the vault’s file can open it."
        case .keyFileAlone: "No master password: only the key file protects this vault. Anyone who has both files can open it."
        }
    }

    static func hint(_ problem: CreateVaultModel.Problem) -> LocalizedStringResource {
        switch problem {
        case .noName: "Enter a name."
        case .unwritableName: "This name holds a character the file cannot store."
        case .notRepeated: "Repeat the password, or show it to check it."
        case .mismatch: "The two passwords are not the same."
        }
    }

    static func text(_ failure: CreateVaultModel.Failure) -> LocalizedStringResource {
        switch failure {
        case .keyFile(let error): error.message
        case .notPlaced(let error): reason(error)
        case .engine(.serialization): "The new vault did not pass the check that Kadbix makes before it writes. No file was created."
        case .engine(.incomplete(removed: true)):
            "The storage service kept only a part of the file. Kadbix deleted that part: no vault was created. Try another place."
        case .engine(.incomplete(removed: false)):
            "The storage service kept only a part of the file, and it is still there. Do not use that file. Try another place."
        case .engine(.otherContents):
            "The file at this place is not the new vault. Kadbix did not touch it, and no vault was created. Try another place."
        case .engine(.doesNotOpen):
            "The file is in its place, but it did not open with this password. Do not use that file, and try again."
        case .engine(.notConfirmed), .unchecked:
            """
            The file was handed to the place you chose, but Kadbix could not read it back. It may be complete: open it with Open \
            Vault before you rely on it.
            """
        }
    }

    private static func reason(_ error: VaultStorageError) -> LocalizedStringResource {
        switch error {
        case .noSpace: "There is no space left there. No vault was created."
        case .notPermitted: "Kadbix is not allowed to put a file there. No vault was created. Try another place."
        case .unavailable: "The storage service does not answer: you may be offline. No vault was created."
        case .notFound, .tooLarge, .failed: "The file could not be put there. No vault was created. Try another place."
        }
    }
}
