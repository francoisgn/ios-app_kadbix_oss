// SPDX-License-Identifier: MPL-2.0
import KDBXKit
import SwiftUI

/// The entry editor (LOT-040 part 2, docs/lots/LOT-040-edit-screens.md): every field of an `EntryDraft`, protected
/// values as secure fields until shown, custom fields (add, rename, delete, protect), tags and expiry, each issue
/// under its field. Shown in place of the entry's detail after Edit, or in a sheet for a new entry; Cancel and Done
/// come from `EditorChrome`. Shared view (ADR 0008): iOS-only modifiers stay inside `#if os(iOS)`.
struct EntryEditorView: View {
    @Bindable var model: EntryEditorModel
    let close: () -> Void

    @Environment(\.scenePhase) private var scenePhase
    @State private var revealed: Set<Reveal> = []
    /// The generator sheet, while it is up.
    @State private var generator: GeneratorModel?

    /// A protected value shown in clear.
    enum Reveal: Hashable {
        case standard(StandardField)
        case custom(UUID)
    }

    var body: some View {
        Form {
            Section {
                valueRow("Title", field: .title)
                valueRow("User Name", field: .userName)
                passwordRow
                valueRow("URL", field: .url)
                valueRow("Notes", field: .notes)
            }
            customFieldsSection
            Section {
                TextField("Tags", text: $model.tagsText)
                    .autocorrectionDisabled()
                issueTexts(model.tagIssues)
            } header: {
                Text("Tags")
            } footer: {
                Text("Separate tags with commas.")
            }
            expirySection
        }
        .navigationTitle(model.isNew ? "New Entry" : "Edit Entry")
        .editorChrome(
            canSave: model.canSave, confirmsCancel: model.confirmsCancel, notice: $model.notice,
            save: { model.save() }, close: close)
        .sheet(item: $generator) { generator in
            // The existing generator, its one action "Use Password" (#97; #39, comment of 2026-12-07).
            GeneratorView(model: generator, purpose: .use { password in model.usePassword(password) })
        }
        // Shown values are hidden again when the editor goes, and as soon as the app is not active.
        .onDisappear { revealed = [] }
        .onChange(of: scenePhase) { if scenePhase != .active { revealed = [] } }
    }

    // MARK: Standard fields

    private func valueRow(_ label: LocalizedStringKey, field: StandardField) -> some View {
        let value = Binding(get: { model.draft[field] }, set: { model.draft[field] = $0 })
        return VStack(alignment: .leading, spacing: 4) {
            caption(label)
            if value.wrappedValue.isNotText {
                binaryValue(label) { model.clearValue(field) }
            }
            HStack {
                textInput(label, text: value.text, secure: value.wrappedValue.isProtected, reveal: .standard(field),
                          multiline: field == .notes)
                if value.wrappedValue.isProtected { revealButton(.standard(field)) }
            }
            issueTexts(model.issues(for: field))
        }
        .urlInput(field == .url)
    }

    /// The password, with the generator next to it (docs/DECISIONS.md, #206: a new entry starts empty).
    private var passwordRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            caption("Password")
            if model.draft.password.isNotText {
                binaryValue("Password") { model.clearValue(.password) }
            }
            HStack {
                textInput("Password", text: $model.draft.password.text, secure: model.draft.password.isProtected,
                          reveal: .standard(.password), multiline: false)
                    .font(.body.monospaced())
                if model.draft.password.isProtected { revealButton(.standard(.password)) }
                Button("Generate Password", systemImage: KadbixSymbol.generator.name) { generator = GeneratorModel() }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.bordered)
            }
            issueTexts(model.issues(for: .password))
        }
    }

    // MARK: Custom fields

    private var customFieldsSection: some View {
        Section {
            ForEach($model.draft.customFields) { $field in
                VStack(alignment: .leading, spacing: 8) {
                    TextField("Field Name", text: $field.key)
                        .autocorrectionDisabled()
                        .font(.caption)
                    if field.isNotText {
                        binaryValue("Value") { model.clearCustomField(field.id) }
                    }
                    HStack {
                        textInput("Value", text: $field.text, secure: field.isProtected, reveal: .custom(field.id),
                                  multiline: false)
                        if field.isProtected { revealButton(.custom(field.id)) }
                    }
                    Toggle("Protected", isOn: $field.isProtected)
                    issueTexts(model.issues(forCustomField: field.id))
                }
            }
            .onDelete { model.removeCustomFields(at: $0) }
            Button("Add Field", systemImage: KadbixSymbol.add.name) { model.addCustomField() }
        } header: {
            Text("Custom Fields")
        } footer: {
            Text("Swipe a field to delete it.")
        }
    }

    // MARK: Expiry

    private var expirySection: some View {
        Section {
            Toggle("Expires", isOn: Binding(get: { model.draft.expires }, set: { model.setExpires($0) }))
            if model.draft.expires {
                DatePicker("Expiry Date", selection: Binding(
                    get: { model.draft.expiryTime?.date ?? .now },
                    set: { model.draft.expiryTime = KDBXTimestamp($0) }))
            }
            if model.issues.contains(.expiryWithoutDate) { issueTexts([.expiryWithoutDate]) }
        } footer: {
            // KeePass entry help: "Expired entries are not deleted/moved automatically".
            Text("An expired entry stays in the vault; it is only marked as expired.")
        }
    }

    // MARK: Parts

    /// A text field, secure while the value is protected and not shown.
    @ViewBuilder private func textInput(
        _ label: LocalizedStringKey, text: Binding<String>, secure: Bool, reveal: Reveal, multiline: Bool
    ) -> some View {
        if secure && !revealed.contains(reveal) {
            SecureField(label, text: text)
        } else if multiline {
            TextField(label, text: text, axis: .vertical)
                .lineLimit(3...)
        } else {
            TextField(label, text: text)
                .autocorrectionDisabled()
        }
    }

    /// The field's name above its value, as on the detail screen; VoiceOver reads it from the field itself.
    private func caption(_ label: LocalizedStringKey) -> some View {
        Text(label).font(.caption).foregroundStyle(.secondary).accessibilityHidden(true)
    }

    /// A stored value that is not text (protected bytes that are not UTF-8, kept byte for byte): typing replaces it,
    /// Clear empties it. Nothing of it is shown.
    private func binaryValue(_ label: LocalizedStringKey, clear: @escaping () -> Void) -> some View {
        HStack {
            Text("Binary value, not shown. Type to replace it.")
                .font(.footnote).foregroundStyle(.secondary)
            Spacer()
            Button("Clear", action: clear)
                .buttonStyle(.bordered)
                .accessibilityLabel(Text("Clear \(Text(label))"))
        }
    }

    private func revealButton(_ reveal: Reveal) -> some View {
        let shown = revealed.contains(reveal)
        return Button(shown ? "Hide" : "Show", systemImage: KadbixSymbol.revealAction(isShown: shown).name) {
            if shown { revealed.remove(reveal) } else { revealed.insert(reveal) }
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.bordered)
    }

    /// The issues of a field, under it: the text says what is wrong, the colour only adds to it.
    private func issueTexts(_ issues: [EntryDraftIssue]) -> some View {
        ForEach(Array(issues.enumerated()), id: \.offset) { item in
            Label {
                Text(Self.message(item.element))
            } icon: {
                Image(systemName: KadbixSymbol.warning.name)
            }
            .font(.footnote)
            .foregroundStyle(.red)
        }
    }

    static func message(_ issue: EntryDraftIssue) -> LocalizedStringKey {
        switch issue {
        case .emptyKey: "Enter a name for this field."
        case .untrimmedKey: "Remove the spaces at the start or end of the name."
        case .reservedKey: "This name is reserved for a standard field."
        case .duplicateKey: "Another field of this entry has this name."
        case .unwritableCharacter: "This text holds a character the file cannot store."
        case .unwritableTag(let tag): "The tag \(tag) holds a character the file cannot store."
        case .expiryWithoutDate: "Choose an expiry date."
        case .notText: "This value is not text. Type a new value, or clear it."
        }
    }
}

private extension View {
    /// The URL field: a URL keyboard, no capitalisation or correction (iOS only, ADR 0008).
    @ViewBuilder func urlInput(_ isURL: Bool) -> some View {
        #if os(iOS)
        if isURL {
            self.keyboardType(.URL).textInputAutocapitalization(.never)
        } else {
            self
        }
        #else
        self
        #endif
    }
}
