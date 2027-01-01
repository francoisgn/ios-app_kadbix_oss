// SPDX-License-Identifier: MPL-2.0
import SwiftUI

/// "Merge Rules" (#387): what a merge does, in words; nothing to set. A page of Settings and of the merge screen. Shared view (ADR 0008).
struct MergeRulesView: View {
    var body: some View {
        List {
            Section { Text(MergeRule.intro) }
            Section {
                ForEach(MergeRule.allCases) { rule in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(rule.title).font(.headline)
                        Text(rule.text)
                    }
                    .padding(.vertical, 4)
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .navigationTitle("Merge Rules")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }
}
