// SPDX-License-Identifier: MPL-2.0
import SwiftUI

/// What could not be opened: a link or an address to copy (no mail app, no browser), or the app's page in Settings.
enum UnopenedLink: Equatable {
    case link(String)
    case settings
}

/// Says that a link did not open and gives the address instead, so that a tap never does nothing (#303, #304).
struct UnopenedLinkAlert: ViewModifier {
    @Binding var link: UnopenedLink?

    func body(content: Content) -> some View {
        content.alert(
            Text("Could Not Open"), isPresented: Binding(get: { link != nil }, set: { if !$0 { link = nil } }), presenting: link
        ) { link in
            if case .link(let address) = link {
                Button("Copy") { Contact.copy(address) }
            }
            Button("Close", role: .cancel) {}
        } message: { link in
            switch link {
            // Breaks after "@" or "/" first (zero-width space): elsewhere the line would end with a hyphen that is not in it.
            case .link(let address): Text(verbatim: address.replacing(/[@\/]/) { "\($0.output)\u{200B}" })
            case .settings: Text("Open the Settings app, find Kadbix in the list of apps, then tap Language.")
            }
        }
    }
}
