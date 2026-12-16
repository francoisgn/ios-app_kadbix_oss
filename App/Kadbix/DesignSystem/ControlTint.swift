// SPDX-License-Identifier: MPL-2.0
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// The tint of the generator's adjustable controls (length slider, switches): dark grey in light mode, the brand yellow
/// (`AccentColor`'s dark value) in dark mode, from the `ControlTint` colour set (docs/DECISIONS.md generator.control_tint,
/// owner decision of #230, which replaces #221's system blue). Never one of the strength colours
/// (`PasswordStrength.color`) and never dependent on the strength: a control that turns yellow, orange, red or green with
/// the value reads as a strength verdict next to the meter. Increase Contrast gives a darker grey in light mode; the
/// yellow already clears 3:1 against the tracks in dark mode (docs/DESIGN.md). Defined once here;
/// `GeneratorDesignTests` pins the colours and checks where they are applied.
enum ControlTint {
    /// The colour set in `Assets.xcassets` (any, dark, and both with high contrast).
    static let asset = "ControlTint"

    static let color = Color(asset)

    #if canImport(UIKit)
    /// The same colour set for a UIKit view, resolved by the view's traits (appearance, Increase Contrast).
    static var uiColor: UIColor { UIColor(named: asset) ?? .label }
    #endif
}

extension View {
    /// Gives a control the controls' tint (`ControlTint`).
    func kadbixControlTint() -> some View {
        tint(ControlTint.color)
    }
}
