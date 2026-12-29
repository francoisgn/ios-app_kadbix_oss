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

    /// The protected values shown in clear: the same reveal as the detail's (#167, `entry.reveal_default`), 30 s or
    /// until tapped again, hidden when the editor goes or the app leaves the foreground (`revealLifetime`).
    @State private var reveal = RevealState<Reveal>()
    /// The protected value being typed: its 30 s run out while it was edited in the last 30 s, it stays shown until
    /// 30 s after its last edit rather than turn into a secure field under the user's fingers, which drops the focus
    /// and can clear the value at the next keystroke (review rounds 1 and 2 of #216; edits reported by `textInput`).
    @FocusState private var editing: Reveal?
    /// The generator sheet, while it is up.
    @State private var generator: GeneratorModel?

    /// A protected value of the editor.
    enum Reveal: Hashable, Sendable {
        case standard(StandardField)
        case custom(UUID)

        var field: EntryDraftFieldRef {
            switch self {
            case .standard(let field): .standard(field)
            case .custom(let id): .custom(id)
            }
        }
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
                    .noAutocapitalization()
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
            save: { model.save() },
            recovery: EditorRecovery(title: model.isNew ? "Choose Another Group…" : "Restore the Entry") { model.leaveRecycleBin() },
            close: { model.closed(); close() })
        .sheet(item: $model.groupPicker) { picker in
            NavigationStack {
                GroupPickerView(model: picker) { chosen in
                    model.groupPicker = nil
                    // Done was tapped before: it goes on.
                    if chosen, model.save() { close() }
                }
            }
        }
        .sheet(item: $generator) { generator in
            // The existing generator, its one action "Use Password" (#97; #39, comment of 2026-12-07).
            GeneratorView(model: generator, purpose: .use { password in model.usePassword(password) })
        }
        .revealLifetime($reveal, sparing: editing)
    }

    // MARK: Standard fields

    private func valueRow(_ label: LocalizedStringKey, field: StandardField) -> some View {
        let value = model.draft[field]
        return VStack(alignment: .leading, spacing: 4) {
            caption(label)
            if value.isNotText {
                binaryValue(name: Text(label)) { model.clearValue(field) }
            } else {
                HStack {
                    textInput(label, text: Binding(get: { model.draft[field].text }, set: { model.draft[field].text = $0 }),
                              secure: value.isProtected, reveal: .standard(field), multiline: field == .notes)
                        .standardInput(field)
                    if value.isProtected { revealButton(.standard(field), name: Text(label)) }
                }
                typedOverNotice(.standard(field), name: Text(label))
            }
            issueTexts(model.issues(for: field))
        }
    }

    /// The password, with the generator next to it (docs/DECISIONS.md, #206: a new entry starts empty).
    private var passwordRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            caption("Password")
            if model.draft.password.isNotText {
                binaryValue(name: Text("Password")) { model.clearValue(.password) }
            } else {
                HStack {
                    textInput("Password", text: $model.draft.password.text, secure: model.draft.password.isProtected,
                              reveal: .standard(.password), multiline: false)
                        .font(.body.monospaced())
                        .standardInput(.password)
                    if model.draft.password.isProtected { revealButton(.standard(.password), name: Text("Password")) }
                    // Next to the eye, the same look: the label colour, never the yellow tint (#228).
                    Button("Generate Password", systemImage: KadbixSymbol.generator.name) { generator = GeneratorModel() }
                        .buttonStyle(CardIconButtonStyle())
                }
                typedOverNotice(.standard(.password), name: Text("Password"))
            }
            issueTexts(model.issues(for: .password))
        }
    }

    // MARK: Custom fields

    private var customFieldsSection: some View {
        Section {
            ForEach($model.draft.customFields) { $field in
                let name = Text(verbatim: field.key)
                VStack(alignment: .leading, spacing: 8) {
                    TextField("Field Name", text: $field.key)
                        .autocorrectionDisabled()
                        .noAutocapitalization()
                        .font(.caption)
                    if field.isNotText {
                        binaryValue(name: name) { model.clearCustomField(field.id) }
                    } else if field.isLocked(shown: reveal.isShown(.custom(field.id))) {
                        lockedSeed(.custom(field.id), name: name)
                    } else {
                        HStack {
                            textInput("Value", text: customText($field),
                                      secure: field.hidesValue && !field.isOneTimePasswordSecret, reveal: .custom(field.id),
                                      multiline: true)
                                .noAutocapitalization()
                                .accessibilityLabel(Text("Value of \(name)"))
                            if field.hidesValue { revealButton(.custom(field.id), name: name) }
                        }
                        typedOverNotice(.custom(field.id), name: name)
                    }
                    Toggle("Protected", isOn: $field.isProtected)
                        .accessibilityLabel(Text("Protect \(name)"))
                    issueTexts(model.issues(forCustomField: field.id))
                }
            }
            .onDelete { model.removeCustomFields(at: $0) }
            // A default-style button in a Form row draws its label in the tint: the label colour instead (#228).
            Button("Add Field", systemImage: KadbixSymbol.add.name) { model.addCustomField() }
                .foregroundStyle(.primary)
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
                    get: { model.expiryPickerDate ?? .now },
                    set: { model.draft.expiryTime = KDBXTimestamp($0) }))
                if model.hasUnreadableExpiry {
                    Text("The stored expiry date cannot be shown. Pick a date to replace it.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            if model.issues.contains(.expiryWithoutDate) { issueTexts([.expiryWithoutDate]) }
        } footer: {
            // KeePass entry help: "Expired entries are not deleted/moved automatically".
            Text("An expired entry stays in the vault; it is only marked as expired.")
        }
    }

    // MARK: Parts

    /// A text field, secure while the value is protected and not shown; each change is reported to the reveal state,
    /// which spares a focused value only while it is being edited.
    private func textInput(
        _ label: LocalizedStringKey, text: Binding<String>, secure: Bool, reveal: Reveal, multiline: Bool
    ) -> some View {
        inputField(label, text: text, secure: secure, reveal: reveal, multiline: multiline)
            .onChange(of: text.wrappedValue) { self.reveal.edited(reveal, at: .now) }
            .onChange(of: text.wrappedValue) { model.typed(in: reveal.field) }
    }

    @ViewBuilder private func inputField(
        _ label: LocalizedStringKey, text: Binding<String>, secure: Bool, reveal: Reveal, multiline: Bool
    ) -> some View {
        if secure && !self.reveal.isShown(reveal) {
            SecureField(label, text: Binding(get: { text.wrappedValue }, set: { new in
                model.willType(new, inHidden: reveal.field)
                text.wrappedValue = new
            }))
                .focused($editing, equals: reveal)
        } else if multiline {
            TextField(label, text: text, axis: .vertical)
                .lineLimit(1...)
                .autocorrectionDisabled()
                .focused($editing, equals: reveal)
        } else {
            TextField(label, text: text)
                .autocorrectionDisabled()
                .focused($editing, equals: reveal)
        }
    }

    /// The field's name above its value, as on the detail screen; VoiceOver reads it from the field itself.
    private func caption(_ label: LocalizedStringKey) -> some View {
        Text(label).font(.caption).foregroundStyle(.secondary).accessibilityHidden(true)
    }

    /// A stored value that is not text (protected bytes that are not UTF-8, kept byte for byte): nothing of it is
    /// shown and no text field is bound to it, so nothing writes it back by accident; Clear is the one way to change it.
    private func binaryValue(name: Text, clear: @escaping () -> Void) -> some View {
        HStack {
            Text("Binary value, not shown. Clear it to type a new value.")
                .font(.footnote).foregroundStyle(.secondary)
            Spacer()
            // A text button: bordered so it reads as one, its label in the label colour, never the yellow tint (#228).
            Button("Clear", action: clear)
                .buttonStyle(.bordered)
                .foregroundStyle(.primary)
                .accessibilityLabel(Text("Clear \(name)"))
        }
    }

    /// The text of a custom field. A one-time-password secret typed into an empty field is shown from its first
    /// character, for 30 s whatever the mode of its eye button (`RevealState.showWhileTyped`), so it is never in a secure
    /// field (`CustomField.isLocked`).
    private func customText(_ field: Binding<EntryDraft.CustomField>) -> Binding<String> {
        Binding(get: { field.wrappedValue.text }, set: { text in
            let key = Reveal.custom(field.wrappedValue.id)
            if field.wrappedValue.isOneTimePasswordSecret, !text.isEmpty { reveal.showWhileTyped(key, at: .now) }
            field.wrappedValue.text = text
        })
    }

    /// A hidden one-time-password secret: no text field, so no stray key replaces it (`CustomField.isLocked`); the eye
    /// button shows it, and it is then edited.
    private func lockedSeed(_ key: Reveal, name: Text) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: "••••••••").font(.body.monospaced())
                    .accessibilityLabel(Text("Value of \(name)")).accessibilityValue(Text("Hidden"))
                Text("Show the value to edit it.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Spacer()
            revealButton(key, name: name)
        }
    }

    @ViewBuilder private func typedOverNotice(_ field: EntryDraftFieldRef, name: Text) -> some View {
        if model.isTypedOver(field) { TypedOverNotice(name: name) { model.putBack(field) } }
    }

    private func revealButton(_ key: Reveal, name: Text) -> some View {
        RevealButton(shown: reveal.isShown(key), name: name) { reveal.toggle(key) }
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
        case .unwritableKey: "This name holds a character the file cannot store."
        case .unwritableCharacter: "This value holds a character the file cannot store."
        case .unwritableTag(let tag): "The tag \(tag) holds a character the file cannot store."
        case .expiryWithoutDate: "Choose an expiry date."
        case .notText: "This value is not text. Clear it to type a new value."
        }
    }
}

private extension View {
    /// Input traits by field (iOS only, ADR 0008): a URL keyboard for the URL; no capitalisation for the URL, the user
    /// name and the password ("alice" stays "alice"); Title and Notes keep the system's sentence capitalisation.
    @ViewBuilder func standardInput(_ field: StandardField) -> some View {
        #if os(iOS)
        switch field {
        case .url: self.keyboardType(.URL).textInputAutocapitalization(.never)
        case .userName, .password: self.textInputAutocapitalization(.never)
        case .title, .notes: self
        }
        #else
        self
        #endif
    }
}

extension View {
    /// No automatic capitalisation (iOS only): custom keys and values, tags and searches are typed as they are stored.
    @ViewBuilder func noAutocapitalization() -> some View {
        #if os(iOS)
        self.textInputAutocapitalization(.never)
        #else
        self
        #endif
    }
}
