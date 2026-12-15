// SPDX-License-Identifier: MPL-2.0
import SwiftUI

/// An entry of the open vault (LOT-025 part 1, #34): tap a field to copy it (local-only, expiring pasteboard);
/// secrets stay masked until revealed from the row's menu; a URL opens only when it is http or https.
/// Shared view (ADR 0008): the pasteboard is behind `SecurePasteboard`.
struct EntryDetailView: View {
    /// Nil once the vault is locked: the screen then shows nothing of the entry.
    let detail: EntryDetail?
    /// Makes the entry's editor for the Edit button (LOT-040); nil: no Edit button.
    var edit: (() -> EntryEditorModel?)?

    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme
    @State private var revealed: Set<Int> = []
    @State private var copied: Int?
    /// The editor while editing: it takes the screen's place, with Cancel and Done instead of Back and Edit, as in
    /// Apple Contacts and Passwords (docs/DECISIONS.md `entry.edit_entry_point`). A tap on a value still copies it.
    @State private var editor: EntryEditorModel?

    var body: some View {
        if let editor, detail != nil {
            EntryEditorView(model: editor, close: { self.editor = nil })
                .navigationBarBackButtonHidden(true)
        } else if let detail {
            List {
                // The dates are information about the entry, not fields: they close the footer of the last section,
                // under its card like the copy note, so they never read as rows (owner feedback F23, #165).
                let last = Self.lastSection(detail)
                if !detail.fields.isEmpty {
                    Section {
                        // Filled fields on top, slightly accented (owner feedback F5, #127).
                        ForEach(detail.fields) { row($0).listRowBackground(Self.filledBackground(colorScheme)) }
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
            }
            .navigationTitle(detail.title.isEmpty ? String(localized: "Untitled") : detail.title)
            .toolbar {
                if let edit {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Edit") {
                            revealed = []
                            editor = edit()
                        }
                    }
                }
            }
            // Revealed secrets do not survive leaving the screen, nor the app going to the background.
            .onDisappear { revealed = [] }
            .onChange(of: scenePhase) { if scenePhase != .active { revealed = [] } }
        } else {
            ContentUnavailableView {
                Label("Entry Not Available", systemImage: KadbixSymbol.lock.name)
            } description: {
                Text("The vault is locked.")
            }
        }
    }

    enum LastSection { case fields, empty, tags, none }

    /// The section whose footer carries the dates: the last one shown.
    static func lastSection(_ detail: EntryDetail) -> LastSection {
        if !detail.tags.isEmpty { return .tags }
        if !detail.emptyStandard.isEmpty { return .empty }
        return detail.fields.isEmpty ? .none : .fields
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
        Button {
            copy(field)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    label(field).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    if copied == field.id {
                        Label("Copied", systemImage: KadbixSymbol.copied.name)
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                value(field)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        // Plain text colour: the yellow tint is never text on a light background (brand.colors).
        .foregroundStyle(.primary)
        .accessibilityHint(Text("Copies the value"))
        .swipeActions(edge: .leading) { extraActions(field) }
        .contextMenu {
            Button("Copy", systemImage: KadbixSymbol.copy.name) {
                copy(field)
            }
            extraActions(field)
        }
    }

    @ViewBuilder private func extraActions(_ field: EntryDetail.Field) -> some View {
        if field.isMasked {
            if revealed.contains(field.id) {
                Button("Hide", systemImage: KadbixSymbol.hide.name) { revealed.remove(field.id) }
            } else {
                Button("Show", systemImage: KadbixSymbol.show.name) { revealed.insert(field.id) }
            }
        }
        // A masked URL is opened only once shown (its menu would otherwise name its host).
        if field.kind == .url, !field.isMasked || revealed.contains(field.id),
           let url = EntryDetail.openableURL(field.text ?? "") {
            // The host that will really open (punycode for a look-alike name), not the text of the field.
            Button(String(localized: "Open \(EntryDetail.openHost(url))"), systemImage: KadbixSymbol.openURL.name) {
                openURL(url)
            }
        }
    }

    /// Copies a value; a value that is not text (non-UTF-8 protected bytes) copies nothing and says nothing.
    private func copy(_ field: EntryDetail.Field) {
        guard let text = field.text else { return }
        copied = SecurePasteboard.copy(text) ? field.id : nil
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
        if field.isMasked && !revealed.contains(field.id) {
            Text(verbatim: "••••••••").font(.body.monospaced()).accessibilityLabel(Text("Hidden"))
        } else {
            Text(verbatim: field.text ?? "")
                .font(field.isMasked ? .body.monospaced() : .body)
                .lineLimit(field.kind == .notes ? nil : 3)
                .multilineTextAlignment(.leading)
        }
    }
}
