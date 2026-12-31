// SPDX-License-Identifier: MPL-2.0
import SwiftUI

/// The state of the edits that are not in the file, for the top of the vault's list.
struct UnsavedChanges {
    var isSaving = false
    var canStop = false
    /// False for a file Kadbix reads but does not write in place (KDBX 3.1…): said before the user edits more.
    var canBeSaved = true
    /// The last save failed and the next one would too (a file that is gone…).
    var nextSaveWouldFail = false
    /// The file has changes that this vault does not have: only a merge saves these, and no lock makes one that has to ask.
    var hasConflict = false
    /// That failure is about the size of the edited vault: an edit can solve it.
    var refusedForSize = false
    var stop: () -> Void = {}

    /// What is said of them.
    var explanation: LocalizedStringResource {
        if isSaving { return "The vault can be read, not edited, until its file is written and checked." }
        guard canBeSaved else {
            return "Kadbix reads the format of this vault but does not write it: your changes stay only until it locks."
        }
        if nextSaveWouldFail { return refusedForSize ? SaveMessage.makeSmaller : SaveMessage.copyByHand }
        if hasConflict { return SaveMessage.mergeBeforeLock }
        return """
        Tap Save to write your changes to the file. Kadbix also tries to save them when you leave the app \
        or when the vault locks by itself.
        """
    }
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
                    Text(changes.explanation).font(.footnote).foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: KadbixSymbol.unsaved.name)
            }
            .accessibilityElement(children: .combine)
            if changes.isSaving && takesLong {
                Button("Stop Saving", action: changes.stop).disabled(!changes.canStop)
            }
        }
        .takesLong(changes.isSaving, after: .seconds(2), $takesLong)
    }
}

extension View {
    /// `takesLong` is true once a save has run for `delay`.
    func takesLong(_ isSaving: Bool, after delay: Duration, _ takesLong: Binding<Bool>) -> some View {
        task(id: isSaving) {
            takesLong.wrappedValue = false
            guard isSaving else { return }
            try? await Task.sleep(for: delay)
            if !Task.isCancelled { takesLong.wrappedValue = true }
        }
    }
}
