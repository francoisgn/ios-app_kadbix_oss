// SPDX-License-Identifier: MPL-2.0
import SwiftUI

/// Under a hidden field that typing emptied (`TypedOver`): says it, and puts the value back.
struct TypedOverNotice: View {
    static let message: LocalizedStringResource = "What you typed replaced the hidden value."

    let name: Text
    let putBack: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(Self.message)
                .font(.footnote).foregroundStyle(.secondary)
            // A text button: bordered so it reads as one, its label in the label colour, never the yellow tint (#228).
            Button("Put the Previous Value Back", action: putBack)
                .buttonStyle(.bordered)
                .foregroundStyle(.primary)
                .accessibilityLabel(Text("Put the previous value of \(name) back"))
        }
    }
}
