// SPDX-License-Identifier: MPL-2.0
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// What the app switcher shows instead of the app (LOT-023, AGENTS.md §3.8): the app's logo and name, nothing else
/// (owner feedback #111: the logo, not a key symbol). Shared view (ADR 0008).
struct PrivacyCoverView: View {
    /// The app icon artwork (`AppIcon.png`, glass K-key), as an image the views can show. Made from the icon, to
    /// redo whenever it changes: `sips -Z 224 AppIcon.png --out KadbixLogo@2x.png` and `-Z 336` for `@3x`.
    nonisolated static let logoAsset = "KadbixLogo"

    var body: some View {
        VStack(spacing: 16) {
            Image(Self.logoAsset)
                .resizable()
                .scaledToFit()
                .frame(width: 112, height: 112)
                // The home-screen icon's continuous rounded corners (about 22 % of the side).
                .clipShape(.rect(cornerRadius: 25, style: .continuous))
            Text(verbatim: "Kadbix").font(.title.weight(.semibold))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.background)
        .accessibilityHidden(true)
    }
}

#if os(iOS)
/// Puts the cover in a window above every other window of the scene, sheets and alerts included, while the scene is
/// not active (a SwiftUI overlay on the root would stay under a presented sheet). Source: `UIWindow.windowLevel`,
/// "Windows are ordered by level" (UIKit, read 2026-12-07).
@MainActor
final class PrivacyCoverWindow {
    weak var scene: UIWindowScene?
    private var window: UIWindow?

    var isShown: Bool { window != nil }
    /// The level of the cover window while shown.
    var windowLevel: UIWindow.Level? { window?.windowLevel }

    func update(_ phase: ScenePhase) {
        if PrivacyCover.covers(phase) { show() } else { hide() }
    }

    private func show() {
        guard window == nil, let scene else { return }
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        window.rootViewController = UIHostingController(rootView: PrivacyCoverView())
        window.isHidden = false
        self.window = window
    }

    private func hide() {
        window?.isHidden = true
        window = nil
    }
}

/// Finds the window scene a view is shown in (one per iPad window), for the cover.
struct WindowSceneReader: UIViewRepresentable {
    let found: (UIWindowScene) -> Void

    func makeUIView(context: Context) -> ReaderView {
        let view = ReaderView()
        view.found = found
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: ReaderView, context: Context) {
        view.found = found
    }

    final class ReaderView: UIView {
        var found: ((UIWindowScene) -> Void)?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let scene = window?.windowScene { found?(scene) }
        }
    }
}
#endif
