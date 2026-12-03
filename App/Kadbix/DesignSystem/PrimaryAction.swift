// SPDX-License-Identifier: MPL-2.0
import SwiftUI

extension View {
    /// Styles the screen's one most likely action as prominent Liquid Glass. One per screen: HIG Buttons, "use a button
    /// that has a prominent visual style for the most likely action in a view"; ADR 0006. Screens use this, never
    /// `.glassProminent` directly, so the rule is checked in one place (`DesignSystemTests`).
    func kadbixPrimaryAction() -> some View {
        buttonStyle(.glassProminent)
    }
}
