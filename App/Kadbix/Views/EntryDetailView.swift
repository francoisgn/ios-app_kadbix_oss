// SPDX-License-Identifier: MPL-2.0
import SwiftUI

/// An entry of the open vault (LOT-025 part 1, #34): tap a field to copy it (local-only, expiring pasteboard);
/// secrets stay masked until revealed from the row's menu; a URL opens only when it is http or https.
/// Shared view (ADR 0008): the pasteboard is behind `SecurePasteboard`.
struct EntryDetailView: View {
    /// Nil once the vault is locked: the screen then shows nothing of the entry.
    let detail: EntryDetail?

    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @State private var revealed: Set<Int> = []
    @State private var copied: Int?

    var body: some View {
        if let detail {
            List {
                Section {
                    ForEach(detail.fields) { row($0) }
                } footer: {
                    Text("Tap a field to copy it. The copy stays on this device and is cleared after \(SecurePasteboard.lifetimeText).")
                }
                if !detail.tags.isEmpty {
                    Section("Tags") {
                        Text(verbatim: detail.tags.joined(separator: ", "))
                    }
                }
                if detail.modified != nil || detail.created != nil {
                    Section {
                        if let modified = detail.modified {
                            Text("Modified \(modified, format: .dateTime)").foregroundStyle(.secondary)
                        }
                        if let created = detail.created {
                            Text("Created \(created, format: .dateTime)").foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle(detail.title.isEmpty ? String(localized: "Untitled") : detail.title)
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

    private func label(_ field: EntryDetail.Field) -> Text {
        guard field.isStandard else { return Text(verbatim: field.key) }
        switch field.key {
        case "UserName": return Text("User Name")
        case "Password": return Text("Password")
        case "URL": return Text("URL")
        case "Notes": return Text("Notes")
        default: return Text(verbatim: field.key)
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
