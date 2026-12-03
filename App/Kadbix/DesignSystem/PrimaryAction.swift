// SPDX-License-Identifier: MPL-2.0
import SwiftUI

extension View {
    /// Styles the screen's one most likely action as prominent Liquid Glass. One per screen: HIG Buttons, "use a button
    /// that has a prominent visual style for the most likely action in a view"; ADR 0006. Screens use this, never
    /// `.glassProminent` directly, so the rule is checked in one place (`DesignSystemTests`).
    /// Black label on the brand yellow (docs/DECISIONS.md brand.colors: yellow is the tint, never text on light).
    func kadbixPrimaryAction() -> some View {
        buttonStyle(.glassProminent)
            .foregroundStyle(.black)
    }
}
