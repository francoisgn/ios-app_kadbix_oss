// SPDX-License-Identifier: MPL-2.0
import SwiftUI

/// Opens What's New, then Languages, over My Vaults at launch (#302, #303; the rule: `LaunchWindows`). The app always
/// starts on My Vaults with no vault open, so nothing covers an unlock screen or a vault, and the app-switcher cover is
/// a window above every sheet. What must be said of a save (`SaveFailureAlert`, #286) comes first.
struct LaunchWindowsPresentation: ViewModifier {
    let windows: LaunchWindows?
    let isHeld: Bool
    @Environment(\.scenePhase) private var scenePhase
    @State private var id = UUID()
    @State private var wasHeld = false
    @State private var current: LaunchWindow?

    func body(content: Content) -> some View {
        content
            .onChange(of: isHeld, initial: true) { if isHeld { wasHeld = true } }
            // Ends when My Vaults leaves the screen too, so a vault opened meanwhile is never covered.
            .task(id: scenePhase == .active && !isHeld) {
                guard scenePhase == .active, !isHeld else { return }
                // What an earlier launch left to say is read once the scene is active (`tellSaveCutShort`): it then holds this.
                // And SwiftUI drops a sheet asked for while an alert still goes away.
                try? await Task.sleep(for: wasHeld ? SaveFailureAlert.pause : .milliseconds(100))
                if !Task.isCancelled, current == nil { show() }
            }
            .sheet(
                item: $current, onDismiss: show,
                content: { LaunchWindowView(window: $0) })
    }

    private func show() {
        current = windows?.next(for: id, isHeld: isHeld)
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
