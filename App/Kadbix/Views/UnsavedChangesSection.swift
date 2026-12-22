// SPDX-License-Identifier: MPL-2.0
import SwiftUI

/// The state of the edits that are not in the file, for the top of the vault's list.
struct UnsavedChanges {
    var isSaving = false
    var canStop = false
    /// False for a file Kadbix reads but does not write in place (KDBX 3.1…): said before the user edits more.
    var canBeSaved = true
    var stop: () -> Void = {}
}

/// "Not Saved", then "Saving…" with a way out of the wait (LOT-041 part 3).
struct UnsavedChangesSection: View {
    let changes: UnsavedChanges
    /// "Stop Saving" shows only when the save takes long: a short one would make a button jump in and out of the list.
    @State private var takesLong = false

    var body: some View {
        Section {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(changes.isSaving ? "Saving…" : "Not Saved").font(.headline)
                    explanation.font(.footnote).foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: KadbixSymbol.unsaved.name)
            }
            .accessibilityElement(children: .combine)
            if changes.isSaving && takesLong {
                Button("Stop Saving", action: changes.stop).disabled(!changes.canStop)
            }
        }
        .task(id: changes.isSaving) {
            takesLong = false
            guard changes.isSaving else { return }
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { takesLong = true }
        }
    }

    private var explanation: Text {
        if changes.isSaving { return Text("The vault can be read, not edited, until its file is written and checked.") }
        guard changes.canBeSaved else {
            return Text("Kadbix reads the format of this vault but does not write it: your changes stay only until it locks.")
        }
        return Text("Tap Save to write your changes to the file. They are lost if the vault locks first.")
    }
}
