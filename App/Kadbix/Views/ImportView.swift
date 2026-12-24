// SPDX-License-Identifier: MPL-2.0
import KDBXKit
import SwiftUI

/// The import's question and sheet, over the open vault (#252); its file picker is RootView's.
struct ImportPresentation: ViewModifier {
    @Bindable var imports: ImportModel
    @State private var askDropped = false

    func body(content: Content) -> some View {
        content
            .alert("Save your changes before importing?", isPresented: $imports.askingToSave.unless($askDropped)) {
                Button("Save and Continue", action: imports.saveFirst)
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("An import starts from a saved vault: if it cannot be saved, the vault goes back to how it was.")
            }
            .askAgain(while: imports.askingToSave, $askDropped)
            .sheet(item: $imports.flow) { flow in
                NavigationStack { ImportView(flow: flow) }
            }
    }
}

/// Whether the bar of the open vault has room for Import (#252).
enum ImportButtonRoom {
    /// Save is a word (docs/DECISIONS.md ui.save_button). Next to it in a narrow bar, a fourth button makes the system put Save
    /// and Lock into a "…" menu, against #193. Import gives way: it needs the changes saved first in any case, and is back once
    /// they are. Seen on a 375 pt screen in French at the largest text size, on iOS 26.5; the widths leave a margin.
    static func hasRoom(width: CGFloat, isLargeText: Bool, showsSave: Bool) -> Bool {
        !showsSave || width >= (isLargeText ? 430 : 350)
    }
}

/// One import, step after step. Shared view (ADR 0008).
struct ImportView: View {
    let flow: ImportFlow

    var body: some View {
        content
            .navigationTitle("Import")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                // One item from start to end. Changed for a "Done" on the other side, it left the iPhone Duo (iOS 27.3) with no bar
                // at all, so no way out but a swipe. The end has its own Done, in the form.
                ToolbarItem(placement: .cancellationAction) {
                    if isEnded {
                        Button("Close", action: flow.dismiss)
                    } else {
                        Button("Cancel", action: flow.dismiss).disabled(!flow.canClose)
                    }
                }
            }
            .interactiveDismissDisabled(!flow.canClose)
    }

    private var isEnded: Bool {
        if case .ended = flow.step { return true }
        return false
    }

    @ViewBuilder private var content: some View {
        switch flow.step {
        case .source, .opening: ImportSourceForm(flow: flow)
        case .preview(let preview): ImportPreviewForm(flow: flow, preview: preview)
        case .running(let stage): ImportProgressForm(flow: flow, stage: stage)
        case .ended(let ending): ImportEndForm(flow: flow, ending: ending)
        }
    }
}

/// The import is written: nothing to do but wait, or stop when a storage service does not answer.
private struct ImportProgressForm: View {
    let flow: ImportFlow
    let stage: ImportFlow.Stage
    @State private var takesLong = false

    var body: some View {
        Form {
            Section {
                HStack(spacing: 12) {
                    ProgressView()
                    Text(ImportMessage.stage(stage))
                }
                .accessibilityElement(children: .combine)
                if takesLong && stage != .importing {
                    // Plain text colour: the yellow tint is never text on a light background (brand.colors).
                    Button("Stop", action: flow.stop).foregroundStyle(.primary).disabled(!flow.canStop)
                }
            }
        }
        // Each stage starts its own wait.
        .takesLong(true, after: .seconds(2), $takesLong)
        .id(stage)
    }
}

/// How the import ended.
private struct ImportEndForm: View {
    let flow: ImportFlow
    let ending: ImportFlow.Ending

    var body: some View {
        Form {
            Section {
                Label {
                    Text(ImportMessage.title(ending)).font(.headline)
                } icon: {
                    Image(systemName: KadbixSymbol.importEnding(isComplete: isComplete).name)
                        .foregroundStyle(isComplete ? .green : .red)
                }
                ForEach(Array(ImportMessage.text(ending, canRetry: flow.canRetry).enumerated()), id: \.offset) { _, text in
                    Text(text)
                }
            }
            if let report {
                Section {
                    LabeledContent("Imported entries", value: report.imported.formatted())
                    LabeledContent("In the group") { Text(verbatim: report.group) }
                }
                if !report.missing.isEmpty {
                    Section("Not Imported") {
                        ForEach(Array(report.missing.enumerated()), id: \.offset) { _, title in Text(verbatim: title) }
                    }
                }
            }
            switch ending {
            case .differing where flow.canRetry: again("Retry", flow.retry)
            case .unchecked: again("Check Again", flow.checkAgain)
            case .notImported: again("Try Again", flow.startOver)
            case .imported, .differing: EmptyView()
            }
            Section {
                Button(action: flow.dismiss) { Text("Done").frame(maxWidth: .infinity) }
                    .kadbixPrimaryAction()
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
            }
        }
    }

    private func again(_ title: LocalizedStringKey, _ action: @escaping () -> Void) -> some View {
        Section {
            // Plain text colour: the yellow tint is never text on a light background (brand.colors).
            Button(title, action: action).foregroundStyle(.primary)
        }
    }

    private var isComplete: Bool {
        if case .imported = ending { return true }
        return false
    }

    private var report: ImportReport? {
        switch ending {
        case .imported(let report), .differing(let report), .unchecked(let report): report
        case .notImported: nil
        }
    }
}
