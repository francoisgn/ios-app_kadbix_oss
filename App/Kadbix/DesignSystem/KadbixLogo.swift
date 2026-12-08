// SPDX-License-Identifier: MPL-2.0
import SwiftUI

/// The app's logo as the app shows it: the app icon artwork (`AppIcon.png`, the K-Key tilted 45°, three glass planes;
/// docs/DESIGN.md "App icon") with the home-screen icon's continuous rounded corners. Used by the app-switcher cover and
/// the empty "My Vaults" screen (owner feedback #111, #116). Shared view (ADR 0008).
struct KadbixLogo: View {
    /// The image set made from the icon, to redo whenever it changes: `AppIcon.png` scaled to 224 px (`@2x`) and
    /// 336 px (`@3x`), for a 112 pt logo.
    nonisolated static let asset = "KadbixLogo"
    /// The home-screen icon's corner radius, about 22.4 % of its side.
    static let cornerRatio: CGFloat = 0.224

    /// The side of the logo, in points.
    var size: CGFloat

    var body: some View {
        Image(Self.asset)
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .clipShape(.rect(cornerRadius: size * Self.cornerRatio, style: .continuous))
            .accessibilityHidden(true)
    }
}
