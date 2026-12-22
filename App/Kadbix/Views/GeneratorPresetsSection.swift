// SPDX-License-Identifier: MPL-2.0
import KDBXKit
import SwiftUI

/// The generator's presets (#136): one button per official text, then the page that quotes them. Under the value, so
/// that the new value and its strength are in view after a tap.
struct GeneratorPresetsSection: View {
    let model: GeneratorModel

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric private var narrowest: CGFloat = 130

    /// As many columns as fit, one at accessibility sizes: a label wraps rather than being cut.
    private var columns: [GridItem] {
        dynamicTypeSize.isAccessibilitySize ? [GridItem(.flexible())] : [GridItem(.adaptive(minimum: narrowest))]
    }

    var body: some View {
        Section {
            LazyVGrid(columns: columns) {
                ForEach(model.presets) { button($0) }
            }
            NavigationLink {
                RecommendationsView()
            } label: {
                Text("Recommendations")
            }
        } header: {
            Text("Presets")
        } footer: {
            if model.mode == .passphrase { Text("Only the sources whose quoted text gives a number of words.") }
        }
    }

    private func button(_ preset: GeneratorPreset) -> some View {
        let isCurrent = model.matches(preset)
        return Button {
            model.apply(preset)
        } label: {
            HStack {
                VStack(alignment: .leading) {
                    Text(verbatim: preset.shortName).font(.headline)
                    Text(verbatim: model.detail(of: preset)).font(.subheadline)
                }
                // A button centres wrapped lines: at accessibility sizes the number sat in the middle, above its unit.
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                // Its room is kept when the preset is not the current one: a tap never moves the labels.
                Image(systemName: KadbixSymbol.copied.name)
                    .opacity(isCurrent ? 1 : 0)
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity)
        }
        // Bordered, in the primary text colour, like Regenerate and Copy (docs/DESIGN.md).
        .buttonStyle(.bordered)
        .foregroundStyle(.primary)
        .accessibilityLabel(Text(verbatim: "\(String(localized: preset.name)), \(model.detail(of: preset))"))
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }
}
