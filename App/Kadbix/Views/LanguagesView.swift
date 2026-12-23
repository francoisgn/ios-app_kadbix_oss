// SPDX-License-Identifier: MPL-2.0
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// "Languages" (#303), at the first launch and in Settings. A tap opens a popup: how to switch (in the system's
/// Settings, see `AppLanguage`), who translated it, and how to help.
struct LanguagesView: View {
    let version: AppVersionInfo
    @State private var chosen: AppLanguage?
    @State private var unopened: UnopenedLink?
    @Environment(\.openURL) private var openURL

    var body: some View {
        List {
            Section {
                ForEach(AppLanguage.all()) { language in
                    Button { chosen = language } label: {
                        HStack {
                            Text(verbatim: language.name)
                            Spacer()
                            if language.isCurrent {
                                Image(systemName: KadbixSymbol.copied.name).foregroundStyle(ControlTint.color)
                                    .accessibilityHidden(true)
                            }
                        }
                    }
                    .foregroundStyle(.primary)
                    .accessibilityAddTraits(language.isCurrent ? .isSelected : [])
                }
            } footer: {
                Text("The language of Kadbix is set in the Settings app. Tap a language to see how.")
            }
        }
        .navigationTitle("Languages")
        .alert(
            Text(verbatim: chosen?.name ?? ""), isPresented: Binding(get: { chosen != nil }, set: { if !$0 { chosen = nil } }),
            presenting: chosen
        ) { language in
            if !language.isCurrent {
                Button("Open Settings") { openSettings(for: language) }
            }
            Button("Help on GitHub") { open(AppLinks.contribute, or: .link(AppLinks.contribute.absoluteString)) }
            Button("Write to the Developer") { open(Contact.mail(version: version), or: .link(Contact.address)) }
            Button("Close", role: .cancel) {}
        } message: { language in
            Text(verbatim: language.message)
        }
        .modifier(UnopenedLinkAlert(link: $unopened))
    }

    private func openSettings(for language: AppLanguage) {
        #if os(iOS)
        // "The URL string you use to deep link to your app's custom settings in the Settings app" (UIKit).
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        open(url, or: .settings(steps: language.switchSteps))
        #endif
    }

    private func open(_ url: URL, or failure: UnopenedLink) {
        openURL(url) { accepted in if !accepted { unopened = failure } }
    }
}
