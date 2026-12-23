// SPDX-License-Identifier: MPL-2.0
import SwiftUI

/// "What's New" (#302): the notes of the running version, at launch and in Settings.
struct WhatsNewView: View {
    let version: AppVersionInfo
    @Environment(\.dynamicTypeSize) private var typeSize
    private var notes: ReleaseNotes { ReleaseNotes.shown(for: version.version) }

    var body: some View {
        List {
            Section {
                ForEach(notes.items, id: \.title.key) { item in
                    // Largest text sizes: the symbol above, the text at full width, as in a vault's row.
                    let layout = typeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                        : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 16))
                    layout {
                        item.symbol.image.font(.title3).frame(minWidth: 28).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.title).font(.headline)
                            Text(item.text).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                    .accessibilityElement(children: .combine)
                }
            } header: {
                Text("Version \(notes.version)")
            }
        }
        .navigationTitle("What’s New")
    }
}
