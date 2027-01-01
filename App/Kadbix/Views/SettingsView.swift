// SPDX-License-Identifier: MPL-2.0
import KDBXKit
import SwiftUI

/// Settings, opened from My Vaults (#198): how hidden values are revealed (#167), the merge rules (#387), What's New (#302),
/// the language (#303), how to write to the developer (#304), then About, the version and build of the running app, so a tester
/// can tell which build they report on. Shared view (ADR 0008): no iOS-only API outside `#if os(iOS)`.
struct SettingsView: View {
    let version: AppVersionInfo
    /// Where the choices are stored (`.standard` in the app).
    let defaults: UserDefaults

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var unopened: UnopenedLink?
    /// The eye button's mode (docs/DECISIONS.md `entry.reveal_default`): read once here, stored on each change; the
    /// eye reads it at each tap (`RevealState.toggle(_:defaults:at:)`), so a change applies to the next reveal.
    @State private var revealMode: RevealMode

    init(version: AppVersionInfo, defaults: UserDefaults = .standard) {
        self.version = version
        self.defaults = defaults
        _revealMode = State(initialValue: RevealMode.stored(in: defaults))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    // Inline: each choice is a row with a check mark, which wraps at every text size (a menu-style
                    // value truncated at AX5 on an iPhone SE, Mac check of #199). The section header shows the title
                    // and names the rows for VoiceOver; the picker's own label is hidden so it is not shown twice.
                    // The check mark is the only sign of the chosen mode: it takes the controls' tint (dark grey in
                    // light mode), never the brand yellow, unreadable on a white row (docs/DECISIONS.md brand.colors).
                    Picker("Reveal Hidden Values", selection: $revealMode) {
                        Text("Show for 30 Seconds").tag(RevealMode.temporary)
                        Text("Show Until Hidden").tag(RevealMode.toggle)
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                    .kadbixControlTint()
                } header: {
                    Text("Reveal Hidden Values")
                } footer: {
                    Text("A shown value is hidden again when the entry closes, the vault locks or Kadbix goes to the background.")
                }
                Section {
                    NavigationLink("Merge Rules") { MergeRulesView() }
                    NavigationLink("What’s New") { WhatsNewView(version: version) }
                    NavigationLink { LanguagesView(version: version) } label: {
                        LabeledContent("Language", value: AppLanguage.all().first(where: \.isCurrent)?.name ?? "")
                    }
                }
                Section("Contact") {
                    Button("Write to the Developer", systemImage: KadbixSymbol.mail.name) {
                        openURL(Contact.mail(version: version)) { accepted in
                            if !accepted { unopened = .link(Contact.address) }
                        }
                    }
                    .foregroundStyle(.primary)
                    // Shown too, for a device without a mail app; a long press copies it.
                    Text(verbatim: Contact.address)
                        .foregroundStyle(.secondary)
                        // On one line: a wrapped address gets a hyphen that is not in it.
                        .lineLimit(1)
                        .minimumScaleFactor(0.3)
                        .textSelection(.enabled)
                }
                Section("About") {
                    // Selectable: a long press copies it into a bug report.
                    Text(version.summary)
                        .textSelection(.enabled)
                    if version.isDevelopmentBuild {
                        // With the commit it was built from (#200): selectable too.
                        Text(version.developmentLabel)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    // Credit of the passphrase word list (docs/THIRD-PARTY.md, DECISIONS.md `generator.wordlist`);
                    // the same string as the generator footer.
                    Text("Words from the EFF large word list (eff.org, CC BY 4.0).")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .onChange(of: revealMode) { _, mode in mode.store(in: defaults) }
            .navigationTitle("Settings")
            .modifier(UnopenedLinkAlert(link: $unopened))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: KadbixSymbol.close.name) { dismiss() }
                }
            }
        }
    }
}
