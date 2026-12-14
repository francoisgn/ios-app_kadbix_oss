// SPDX-License-Identifier: MPL-2.0
import SwiftUI

/// Settings, opened from My Vaults (#198). For now one section, About: the version and build of the running app, so a
/// tester can tell which build they report on. Shared view (ADR 0008): no iOS-only API outside `#if os(iOS)`.
struct SettingsView: View {
    let version: AppVersionInfo

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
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
            .navigationTitle("Settings")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: KadbixSymbol.close.name) { dismiss() }
                }
            }
        }
    }
}
