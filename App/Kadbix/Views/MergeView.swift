// SPDX-License-Identifier: MPL-2.0
import KDBXKit
import SwiftUI

/// The merge's sheet, over the open vault (LOT-042, #41).
struct MergePresentation: ViewModifier {
    let session: VaultSession
    /// The merge on screen: asked for once no alert is there, or SwiftUI drops the sheet.
    @State private var shown: MergeFlow?
    /// The last one shown.
    @State private var last: MergeFlow?

    func body(content: Content) -> some View {
        content
            .task(id: session.merges.flow?.id) {
                guard let flow = session.merges.flow else { return shown = nil }
                await AlertsOnScreen.gone()
                if session.merges.flow === flow { shown = flow }
            }
            .sheet(item: $shown, onDismiss: swiped, content: { flow in
                NavigationStack { MergeView(flow: flow, session: session) }
                    // Room for two versions of a value on iPad; an iPhone's sheet is the same.
                    .presentationSizing(.page)
                    .onAppear { last = flow }
            })
    }

    /// A swipe takes the sheet away and not the merge. When the merge went first, or another one took its place, nothing is left to do.
    private func swiped() {
        guard shown == nil else { return }
        last?.dismiss()
        last = nil
    }
}

/// One merge, step after step. Shared view (ADR 0008).
struct MergeView: View {
    let flow: MergeFlow
    let session: VaultSession

    var body: some View {
        content
            .navigationTitle(Text(MergeMessage.title))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: flow.dismiss).disabled(!flow.canClose)
                }
            }
            // A swipe would lose what was chosen or typed.
            .interactiveDismissDisabled(!flow.canSwipeAway)
    }

    @ViewBuilder private var content: some View {
        switch flow.step {
        case .waiting, .reading: MergeProgressForm(flow: flow, isSaving: false)
        case .saving: MergeProgressForm(flow: flow, isSaving: true)
        case .locked(let error): MergeKeyForm(flow: flow, error: error)
        case .choosing(let listing): MergeChoiceList(flow: flow, listing: listing, session: session)
        case .failed(let failure): MergeFailureForm(flow: flow, failure: failure)
        }
    }
}

/// The file is read, or the merge is written: nothing to do but wait. Cancel ends the reading; "Stop", the save.
private struct MergeProgressForm: View {
    let flow: MergeFlow
    let isSaving: Bool
    @State private var takesLong = false

    var body: some View {
        Form {
            Section {
                HStack(spacing: 12) {
                    ProgressView()
                    Text(isSaving ? "Saving…" : "Comparing the two versions…")
                }
                .accessibilityElement(children: .combine)
                if isSaving && takesLong {
                    // Plain text colour: the yellow tint is never text on a light background (brand.colors).
                    Button("Stop", action: flow.stop).foregroundStyle(.primary).disabled(!flow.canStop)
                }
            }
        }
        .takesLong(isSaving, after: .seconds(2), $takesLong)
    }
}

/// Nothing was merged: why, and that the changes are still here.
private struct MergeFailureForm: View {
    let flow: MergeFlow
    let failure: MergeFlow.Failure

    var body: some View {
        Form {
            Section {
                Label {
                    Text("Not Merged").font(.headline)
                } icon: {
                    Image(systemName: KadbixSymbol.warning.name).foregroundStyle(.red)
                }
                Text(MergeMessage.failure(failure))
                Text(MergeMessage.editsKept)
            }
            Section {
                Button("Try Again", action: flow.tryAgain).foregroundStyle(.primary)
            }
        }
    }
}

/// The differences and the conflicts, on one screen (owner, #41).
private struct MergeChoiceList: View {
    let flow: MergeFlow
    let listing: MergeListing
    let session: VaultSession

    var body: some View {
        List {
            Section {
                Text(flow.hasChangedAgain ? MergeMessage.changedAgain : MergeMessage.intro)
                if listing.questions.isEmpty && listing.fromFile.isEmpty { Text(MergeMessage.nothingNew) }
                NavigationLink("Merge Rules") {
                    MergeRulesView()
                        // Here too: a swipe would lose what was chosen.
                        .interactiveDismissDisabled(!flow.canSwipeAway)
                }
            }
            ForEach(Array(listing.questions.enumerated()), id: \.element.id) { index, question in
                MergeQuestionSection(
                    question: question, number: index + 1, count: listing.questions.count, chosen: flow.side(of: question),
                    choose: { flow.choose($0, for: question) })
            }
            changes("Coming from the File", listing.fromFile)
            changes("Your Changes", listing.toFile)
            Section {
                Toggle("Always Merge Automatically", isOn: Binding(
                    get: { session.mergesAutomatically }, set: { session.mergesAutomatically = $0 }))
                    .kadbixControlTint()
                    // Kept with the row of the vault: a vault that could not be listed has none.
                    .disabled(session.openRow == nil)
            } footer: {
                Text(MergeMessage.automatic)
            }
        }
        // In reach whatever the length of the list.
        .safeAreaInset(edge: .bottom) {
            Button(action: flow.merge) { Text("Merge and Save").frame(maxWidth: .infinity) }
                .kadbixPrimaryAction()
                .controlSize(.large)
                .padding()
        }
    }

    @ViewBuilder private func changes(_ title: LocalizedStringKey, _ rows: [MergeListing.Change]) -> some View {
        if !rows.isEmpty {
            Section(title) {
                ForEach(rows) { row in
                    MergeItemLabel(item: row.item, texts: [MergeMessage.text(row)] + [row.place].compactMap(\.self))
                }
            }
        }
    }
}

/// An item's symbol and name, with what is said of it below; VoiceOver reads them together.
private struct MergeItemLabel: View {
    let item: MergeListing.Item
    var texts: [String] = []

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                // Verbatim: a name is not Markdown.
                Text(verbatim: MergeMessage.name(item))
                ForEach(Array(texts.enumerated()), id: \.offset) { _, text in
                    Text(verbatim: text).font(.footnote).foregroundStyle(.secondary)
                }
            }
        } icon: {
            Image(systemName: KadbixSymbol.merged(item.kind).name)
        }
        .accessibilityElement(children: .combine)
    }
}

/// One conflict: what it is about, then the two versions, one of them chosen.
private struct MergeQuestionSection: View {
    let question: MergeListing.Question
    let number: Int
    let count: Int
    let chosen: MergeSide
    let choose: (MergeSide) -> Void

    var body: some View {
        Section {
            MergeItemLabel(item: question.item, texts: [String(localized: MergeMessage.kind(question.kind))] + named)
            // Rows of its own, as the import's destination: an inline picker keeps its check mark in the brand yellow.
            ForEach(MergeSide.allCases, id: \.self) { side in
                Button { choose(side) } label: { row(side) }
                    .accessibilityAddTraits(chosen == side ? .isSelected : [])
            }
        } header: {
            Text("Conflict \(number.formatted()) of \(count.formatted())")
        } footer: {
            Text(MergeMessage.rule(question.kind, for: question.item.kind))
        }
    }

    /// What differs without being shown.
    private var named: [String] {
        guard !question.named.isEmpty else { return [] }
        return [String(localized: "Also different, not shown: \(MergeMessage.names(question.named))")]
    }

    private func row(_ side: MergeSide) -> some View {
        let version = question.version(side)
        return HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 4) {
                Text(MergeMessage.choice(side, for: question.kind, place: version.place)).foregroundStyle(Color.primary)
                Text(verbatim: origin(side, version)).font(.footnote).foregroundStyle(Color.secondary)
                ForEach(Array(version.values.enumerated()), id: \.offset) { _, value in
                    Text(verbatim: line(value)).font(.footnote).foregroundStyle(Color.primary).lineLimit(6)
                }
            }
            Spacer()
            if chosen == side {
                Image(systemName: KadbixSymbol.chosen.name).fontWeight(.semibold).foregroundStyle(ControlTint.color)
                    // Said as "selected".
                    .accessibilityHidden(true)
            }
        }
    }

    /// Where this version is, when it was changed, and whether Kadbix suggests it.
    private func origin(_ side: MergeSide, _ version: MergeListing.Version) -> String {
        [
            String(localized: MergeMessage.side(side)),
            version.modified.map { $0.formatted(date: .abbreviated, time: .shortened) },
            question.suggested == side ? String(localized: "Suggested") : nil
        ].compactMap(\.self).joined(separator: " · ")
    }

    private func line(_ value: MergeListing.Value) -> String {
        let text = value.text.isEmpty ? String(localized: "Empty") : value.text
        // A setting has one value, and the section names it.
        guard value.difference != .other else { return text }
        return String(localized: "\(MergeMessage.difference(value.difference)): \(text)")
    }
}
