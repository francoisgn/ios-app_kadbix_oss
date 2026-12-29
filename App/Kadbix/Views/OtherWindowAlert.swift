// SPDX-License-Identifier: MPL-2.0
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// Says that a vault is open in another window, and goes there (docs/DECISIONS.md ui.one_vault_per_window).
struct OtherWindowAlert: ViewModifier {
    @Bindable var window: SessionWindow

    func body(content: Content) -> some View {
        content.alert(
            Text("“\(window.elsewhere?.name ?? "")” is open in another window"),
            isPresented: Binding(get: { window.elsewhere != nil }, set: { if !$0 { window.elsewhere = nil } }),
            presenting: window.elsewhere
        ) { elsewhere in
            Button("Show That Window") { elsewhere.show() }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Kadbix never opens the same vault twice: changes made in two windows could be lost.")
        }
    }
}

#if os(iOS)
extension SessionWindow {
    /// The scene this window is in: what `show` brings to the front.
    func found(_ scene: UIWindowScene) {
        show = { [weak scene] in
            guard let scene else { return }
            UIApplication.shared.activateSceneSession(for: UISceneSessionActivationRequest(session: scene.session))
        }
    }
}
#endif
