// SPDX-License-Identifier: MPL-2.0
import SwiftUI

/// "What's New" (#302): the notes of the running version, at launch and in Settings.
struct WhatsNewView: View {
    let version: AppVersionInfo
    private var notes: ReleaseNotes { ReleaseNotes.shown(for: version.version) }

    var body: some View {
        List {
            Section {
                ForEach(notes.items, id: \.title.key) { item in
                    Label {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.title).font(.headline)
                            Text(item.text).font(.subheadline).foregroundStyle(.secondary)
                        }
                    } icon: {
                        item.symbol.image.foregroundStyle(.primary)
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
