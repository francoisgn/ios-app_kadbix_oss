// SPDX-License-Identifier: MPL-2.0
import SwiftUI

/// Under a hidden field that typing emptied (`TypedOver`): says it, and puts the value back.
struct TypedOverNotice: View {
    let name: Text
    let putBack: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("What you typed replaced the hidden value.")
                .font(.footnote).foregroundStyle(.secondary)
            // A text button: bordered so it reads as one, its label in the label colour, never the yellow tint (#228).
            Button("Put the Previous Value Back", action: putBack)
                .buttonStyle(.bordered)
                .foregroundStyle(.primary)
                .accessibilityLabel(Text("Put the previous value of \(name) back"))
        }
        // The field shows only dots: VoiceOver has nothing else to tell that the rest went.
        .onAppear {
            AccessibilityNotification.Announcement(String(localized: "What you typed replaced the hidden value.")).post()
        }
    }
}
