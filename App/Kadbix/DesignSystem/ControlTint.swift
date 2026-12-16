// SPDX-License-Identifier: MPL-2.0
import SwiftUI

/// The tint of the generator's adjustable controls (length slider, switches): the system's blue, not the brand yellow
/// and never one of the strength colours (`PasswordStrength.color`), since a slider or a switch in yellow, orange, red
/// or green next to the strength meter reads as a strength verdict (#221, owner decision « System »,
/// docs/DECISIONS.md generator.control_tint). « System » read as the system blue: the switches' own system default is
/// green, a strength colour; the owner confirms the reading on the screenshots. Defined once here; `GeneratorDesignTests`
/// checks where it is applied.
enum ControlTint {
    static let color: Color = .blue
}

extension View {
    /// Gives a control the controls' tint (`ControlTint`).
    func kadbixControlTint() -> some View {
        tint(ControlTint.color)
    }
}
