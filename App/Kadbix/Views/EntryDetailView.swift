// SPDX-License-Identifier: MPL-2.0
import KDBXKit
import SwiftUI

/// An entry of the open vault (LOT-025, #34): tap a field to copy it (local-only, expiring pasteboard,
/// docs/DECISIONS.md `entry.tap_action`), or its copy button on the right (#167); secrets stay masked until the eye
/// button shows them, for 30 s or until tapped again (`entry.reveal_default`); a URL opens only when it is http or https.
/// Shared view (ADR 0008): the pasteboard is behind `SecurePasteboard`.
struct EntryDetailView: View {
    /// Nil once the vault is locked, or the entry is deleted for good: the screen then shows nothing of the entry.
    let detail: EntryDetail?
    /// Why there is no detail.
    var isLocked = true
    /// Makes the entry's editor for the Edit button (LOT-040); nil: no Edit button.
    var edit: (() -> EntryEditorModel?)?
    /// Restore, Move (#213) and Delete (#299); nil: none of them.
    var place: PlaceActions?

    @Environment(\.openURL) private var openURL
    @Environment(\.colorScheme) private var colorScheme
    /// The values shown in clear (by field id), hidden again on time, on lock, when the screen goes and when the app
    /// leaves the foreground (`revealLifetime`).
    @State private var reveal = RevealState<Int>()
    @State private var copied: CopiedRow?
    /// The editor while editing: it takes the screen's place, with Cancel and Done instead of Back and Edit, as in
    /// Apple Contacts and Passwords (docs/DECISIONS.md `entry.edit_entry_point`). A tap on a value still copies it.
    @State private var editor: EntryEditorModel?

    /// The row that says "Copied".
    enum CopiedRow: Equatable {
        case field(Int)
        /// The one-time code of a time step: the mark goes with that code, never next to the one that follows.
        case code(step: UInt64)
    }

    var body: some View {
        content
            .revealLifetime($reveal)
            // The vault locked or closed: nothing stays shown for when it opens again.
            .onChange(of: detail == nil) { if detail == nil { reveal.hideAll() } }
            // "Copied" is about the value that was on screen: another one never takes it over.
            .onChange(of: detail?.copyable) { copied = nil }
    }

    @ViewBuilder private var content: some View {
        if let editor, detail != nil {
            EntryEditorView(model: editor, close: { self.editor = nil })
                .navigationBarBackButtonHidden(true)
        } else if let detail {
            List {
                // The dates are information about the entry, not fields: they close the footer of the last section,
                // under its card like the copy note, so they never read as rows (owner feedback F23, #165).
                let last = Self.lastSection(detail)
                if !detail.fields.isEmpty || detail.oneTimeCode != nil {
                    Section {
                        // Filled fields on top, slightly accented (owner feedback F5, #127).
                        ForEach(detail.fieldsBeforeCode) { row($0).listRowBackground(Self.filledBackground(colorScheme)) }
                        if let code = detail.oneTimeCode { codeRow(code) }
                        ForEach(detail.fieldsAfterCode) { row($0).listRowBackground(Self.filledBackground(colorScheme)) }
                    } footer: {
                        VStack(alignment: .leading, spacing: 8) {
                            let lifetime = SecurePasteboard.lifetimeText()
                            Text("Tap a field to copy it. The copy stays on this device and is cleared after \(lifetime).")
                            if last == .fields { datesFooter(detail) }
                        }
                    }
                }
                if !detail.emptyStandard.isEmpty {
                    // Empty standard fields stay listed, dimmed: nothing to copy, no menu.
                    Section {
                        ForEach(detail.emptyStandard, id: \.self) { key in
                            // The field's name stays readable (secondary); only "Empty" is dimmed (review of #128).
                            VStack(alignment: .leading, spacing: 4) {
                                label(standardKey: key).font(.caption).foregroundStyle(.secondary)
                                Text("Empty").foregroundStyle(.tertiary)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    } footer: {
                        if last == .empty { datesFooter(detail) }
                    }
                }
                if !detail.tags.isEmpty {
                    Section {
                        Text(verbatim: detail.tags.joined(separator: ", "))
                    } header: {
                        Text("Tags")
                    } footer: {
                        if last == .tags { datesFooter(detail) }
                    }
                }
                // At the end of the list, as in Apple Contacts: a fourth button would not fit a narrow window's bar without a
                // "…" menu (#193), and next to Move it would be easy to tap by mistake.
                if let place, place.isOffered {
                    Section {
                        Button("Delete Entry", systemImage: KadbixSymbol.delete.name, role: .destructive, action: place.delete)
                            .foregroundStyle(place.isSaving ? Color.secondary : DestructiveColor.label(colorScheme))
                            .disabled(place.isSaving)
                    }
                }
            }
            .navigationTitle(detail.title.isEmpty ? String(localized: "Untitled") : detail.title)
            .toolbar {
                // Visible, not in a "…" menu (#193).
                if let place, place.isOffered {
                    if place.isRestorable {
                        ToolbarItem(placement: .primaryAction) {
                            Button("Restore", systemImage: KadbixSymbol.restore.name, action: place.restore).disabled(place.isSaving)
                        }
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Button("Move…", systemImage: KadbixSymbol.move.name, action: place.move).disabled(place.isSaving)
                    }
                }
                if let edit {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Edit") {
                            reveal.hideAll()
                            copied = nil
                            editor = edit()
                        }
                    }
                }
            }
        } else {
            ContentUnavailableView {
                Label("Entry Not Available", systemImage: KadbixSymbol.lock.name)
            } description: {
                Text(isLocked ? "The vault is locked." : "This item is no longer in the vault.")
            }
        }
    }

    enum LastSection { case fields, empty, tags, none }

    /// The section whose footer carries the dates: the last one shown.
    static func lastSection(_ detail: EntryDetail) -> LastSection {
        if !detail.tags.isEmpty { return .tags }
        if !detail.emptyStandard.isEmpty { return .empty }
        return detail.fields.isEmpty && detail.oneTimeCode == nil ? .none : .fields
    }

    /// Modified and created, as footer text (#165).
    @ViewBuilder private func datesFooter(_ detail: EntryDetail) -> some View {
        if detail.modified != nil || detail.created != nil {
            VStack(alignment: .leading, spacing: 2) {
                if let modified = detail.modified {
                    Text("Modified \(modified, format: .dateTime)")
                }
                if let created = detail.created {
                    Text("Created \(created, format: .dateTime)")
                }
            }
        }
    }

    private func row(_ field: EntryDetail.Field) -> some View {
        HStack(spacing: 8) {
            if field.canCopy {
                // A tap on the value copies it (docs/DECISIONS.md `entry.tap_action`).
                Button {
                    copy(field)
                } label: {
                    rowText(field)
                }
                // Plain text colour: the yellow tint is never text on a light background (brand.colors).
                .foregroundStyle(.primary)
                .accessibilityHint(Text("Copies the value"))
            } else {
                // Nothing to copy (an empty or non-text value): no tap, no hint that promises a copy (review of #216).
                rowText(field).accessibilityElement(children: .combine)
            }
            // On the right, the eye next to the copy button (#167); neither for an empty or non-text value.
            if field.canReveal {
                RevealButton(shown: reveal.isShown(field.id), name: label(field)) { reveal.toggle(field.id) }
            }
            if field.canCopy {
                CopyButton(name: label(field), isCopied: isCopied(field)) { copy(field) }
            }
        }
        .swipeActions(edge: .leading) { extraActions(field) }
        .contextMenu {
            if field.canCopy {
                Button("Copy", systemImage: KadbixSymbol.copy.name) {
                    copy(field)
                }
            }
            extraActions(field)
        }
    }

    /// The one-time code (part 2): one more filled row, copied like the others.
    private func codeRow(_ code: OneTimeCode) -> some View {
        let copy = { copied = OneTimeCodeRow.copy(code).map { .code(step: $0) } }
        var copiedStep: UInt64?
        if case .code(let step) = copied { copiedStep = step }
        return OneTimeCodeRow(code: code, copiedStep: copiedStep, copy: copy)
            .listRowBackground(Self.filledBackground(colorScheme))
    }

    /// The field's name above its value, and "Copied" after a copy.
    private func rowText(_ field: EntryDetail.Field) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            FieldCaption(name: label(field), isCopied: isCopied(field))
            value(field)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Show and Hide are the row's eye button now (#167); the menu keeps Copy and Open.
    @ViewBuilder private func extraActions(_ field: EntryDetail.Field) -> some View {
        // A masked URL is opened only once shown (its menu would otherwise name its host).
        if field.kind == .url, !field.isMasked || reveal.isShown(field.id),
           let url = EntryDetail.openableURL(field.text ?? "") {
            // The host that will really open (punycode for a look-alike name), not the text of the field.
            Button(String(localized: "Open \(EntryDetail.openHost(url))"), systemImage: KadbixSymbol.openURL.name) {
                openURL(url)
            }
        }
    }

    private func isCopied(_ field: EntryDetail.Field) -> Bool { copied == .field(field.id) }

    /// The row's tap and its copy button: copies the value; a refused copy clears the "Copied" mark and changes nothing
    /// else (a hidden value stays hidden).
    private func copy(_ field: EntryDetail.Field) {
        copied = Self.copy(field) ? .field(field.id) : nil
    }

    /// Copies a value through the secure pasteboard (local-only, expiring after the stored lifetime,
    /// docs/DECISIONS.md `security.clipboard_lifetime`); a value that is not text (non-UTF-8 protected bytes) copies
    /// nothing, nor does an empty one. `pasteboard` is a test double's seam.
    @MainActor
    static func copy(
        _ field: EntryDetail.Field, now: Date = .now, defaults: UserDefaults = .standard,
        pasteboard: @MainActor (String, Date, UserDefaults) -> Bool = { SecurePasteboard.copy($0, now: $1, defaults: $2) }
    ) -> Bool {
        guard field.canCopy, let text = field.text else { return false }
        return pasteboard(text, now, defaults)
    }

    /// The accent of filled rows, set apart from the empty rows' default card: a light grey in light (darker than the
    /// white card), a lighter grey in dark (brighter than the dark card): review of #128, the first version sank in dark.
    static func filledBackground(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(white: 0.20) : Color(white: 0.90)
    }

    private func label(_ field: EntryDetail.Field) -> Text {
        guard field.isStandard else { return Text(verbatim: field.key) }
        return label(standardKey: field.key)
    }

    private func label(standardKey: String) -> Text {
        switch standardKey {
        case "UserName": return Text("User Name")
        case "Password": return Text("Password")
        case "URL": return Text("URL")
        case "Notes": return Text("Notes")
        default: return Text(verbatim: standardKey)
        }
    }

    @ViewBuilder private func value(_ field: EntryDetail.Field) -> some View {
        switch field.display(revealed: reveal.isShown(field.id)) {
        case .empty:
            Text("Empty").foregroundStyle(.tertiary)
        case .masked:
            Text(verbatim: "••••••••").font(.body.monospaced()).accessibilityLabel(Text("Hidden"))
        case .clear(let text):
            Text(verbatim: text)
                .font(field.isMasked ? .body.monospaced() : .body)
                .lineLimit(field.kind == .notes ? nil : 3)
                .multilineTextAlignment(.leading)
        }
    }
}
