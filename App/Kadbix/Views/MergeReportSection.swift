// SPDX-License-Identifier: MPL-2.0
import SwiftUI

/// What the last merge brought, on top of the vault's list until it is read (LOT-042, #41). In the list, not in an alert: it waits for
/// a vault that was merged while the app was away.
struct MergeReportSection: View {
    let report: MergeReport
    let read: () -> Void

    var body: some View {
        Section {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(MergeMessage.title(report)).font(.headline)
                    Text(report.isEmpty
                        ? "The file had changed, with nothing that this vault does not have. Your changes are saved."
                        : "The changes of the file and yours are saved together.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: KadbixSymbol.merge.name)
            }
            .accessibilityElement(children: .combine)
            ForEach(Array(MergeMessage.lines(report).enumerated()), id: \.offset) { _, line in
                LabeledContent {
                    Text(line.number, format: .number)
                } label: {
                    Text(line.label)
                }
            }
            // Plain text colour: the yellow tint is never text on a light background (brand.colors).
            Button("Hide This Summary", action: read).foregroundStyle(.primary)
        }
    }
}
