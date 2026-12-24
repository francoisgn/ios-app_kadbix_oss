// SPDX-License-Identifier: MPL-2.0
import SwiftUI

/// The colour of deleting where the app draws it: the system's red is too pale for small text (3.6:1 under white, measured on
/// #FF383C). `EntryButtonContrastTests` checks both at 4.5:1.
enum DestructiveColor {
    /// Behind a white title.
    static let fill = Color(red: 0.78, green: 0, blue: 0.07)

    /// A label on a card.
    static func label(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 1, green: 0.41, blue: 0.38) : fill
    }
}

/// What a swipe's buttons are drawn on. The system writes their title in white, on a pale grey without a tint.
enum SwipeTint {
    /// 5.3:1 as drawn, light and dark.
    static let action = Color(white: 0.35)
    static let delete = DestructiveColor.fill
}
