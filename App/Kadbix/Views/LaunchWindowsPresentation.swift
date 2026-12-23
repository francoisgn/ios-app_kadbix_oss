// SPDX-License-Identifier: MPL-2.0
import SwiftUI

/// Opens What's New, then Languages, over My Vaults at launch (#302, #303; the rule: `LaunchWindows`). The app always
/// starts on My Vaults with no vault open, so nothing covers an unlock screen or a vault, and the app-switcher cover is
/// a window above every sheet.
struct LaunchWindowsPresentation: ViewModifier {
    @State private var id = UUID()
    @State private var started = false
    @State private var current: LaunchWindow?

    func body(content: Content) -> some View {
        content
            .onAppear {
                guard !started else { return }
                started = true
                current = LaunchWindows.shared.next(for: id)
            }
            .sheet(
                item: $current, onDismiss: { current = LaunchWindows.shared.next(for: id) },
                content: { LaunchWindowView(window: $0) })
    }
}

/// One launch window: its page, and the button that closes it.
struct LaunchWindowView: View {
    let window: LaunchWindow
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                switch window {
                case .whatsNew: WhatsNewView(version: .current)
                case .languages: LanguagesView(version: .current)
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button { dismiss() } label: {
                    Text("Continue").frame(maxWidth: .infinity)
                }
                .kadbixPrimaryAction()
                .controlSize(.large)
                .padding()
            }
        }
    }
}
