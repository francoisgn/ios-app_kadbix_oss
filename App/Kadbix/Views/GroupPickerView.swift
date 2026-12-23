// SPDX-License-Identifier: MPL-2.0
import KDBXKit
import SwiftUI

/// The group picker of "Move…" and "Choose Another Group…" (#213): one tap on a group does it, as in Apple Mail. A group
/// that cannot be chosen stays in the list, with the reason under its name and no button. Shared view (ADR 0008).
struct GroupPickerView: View {
    @Bindable var model: GroupPickerModel
    /// `chosen`: a group was picked; false: Cancel.
    let close: (_ chosen: Bool) -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        List {
            Section {
                ForEach(model.destinations) { row($0) }
            } header: {
                Text(verbatim: String(localized: PlaceMessage.prompt(model.name)))
                    .textCase(nil)
            } footer: {
                if model.isSaving { Text(PlaceMessage.reason(.saving)) }
            }
        }
        .navigationTitle("Choose a Group")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { close(false) }
            }
        }
        .alert(
            Text(PlaceMessage.title(.refused(.other))),
            isPresented: Binding(get: { model.refusal != nil }, set: { if !$0 { model.refusal = nil } }),
            presenting: model.refusal
        ) { refusal in
            Button("OK", role: .cancel) {
                model.refusal = nil
                if refusal == .gone { close(false) }
            }
        } message: { refusal in
            Text(PlaceMessage.reason(refusal))
        }
    }

    @ViewBuilder private func row(_ destination: MoveDestination) -> some View {
        if destination.refusal == nil {
            Button {
                if model.choose(destination) { close(true) }
            } label: {
                name(destination)
            }
            // The yellow tint is never text on a light background (brand.colors).
            .foregroundStyle(model.isSaving ? .secondary : .primary)
            .disabled(model.isSaving)
            .accessibilityValue(Text(verbatim: place(destination)))
        } else {
            // Not a disabled button: the system would dim the reason until it cannot be read.
            name(destination)
                .foregroundStyle(.secondary)
                .accessibilityElement(children: .combine)
                .accessibilityValue(Text(verbatim: place(destination)))
        }
    }

    private func name(_ destination: MoveDestination) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: UnlockModel.shownName(destination.name))
                if let caption = caption(destination) {
                    Text(caption).font(.footnote).foregroundStyle(Color.secondary)
                }
            }
        } icon: {
            Image(systemName: KadbixSymbol.group.name)
        }
        .padding(.leading, indent(destination.depth))
    }

    private func caption(_ destination: MoveDestination) -> LocalizedStringResource? {
        if let refusal = destination.refusal { return PlaceMessage.caption(refusal) }
        return destination.depth == 0 ? "Top group" : nil
    }

    /// The tree, up to a depth that leaves room for the names; VoiceOver hears the group above instead.
    private func indent(_ depth: Int) -> CGFloat {
        CGFloat(min(depth, 6)) * (typeSize.isAccessibilitySize ? 8 : 20)
    }

    private func place(_ destination: MoveDestination) -> String {
        destination.parentName.map { String(localized: PlaceMessage.inside(UnlockModel.shownName($0))) } ?? ""
    }
}

/// The group picker's sheet and what is said of a restore or a move, over whichever screen of the vault asked for it.
struct PlacesPresentation: ViewModifier {
    @Bindable var places: PlacesModel
    /// Kept while the alert goes away: its title does not change under the user's eyes.
    @State private var shown: PlaceNotice?
    @State private var dropped = false

    func body(content: Content) -> some View {
        content
            .sheet(item: $places.picker) { picker in
                NavigationStack { GroupPickerView(model: picker) { _ in places.picker = nil } }
            }
            .onChange(of: places.notice, initial: true) { if let notice = places.notice { shown = notice } }
            .alert(
                Text(PlaceMessage.title(places.notice ?? shown ?? .refused(.other))),
                isPresented: Binding(get: { places.notice != nil }, set: { if !$0 { places.notice = nil } }).unless($dropped),
                presenting: places.notice
            ) { _ in
                Button("OK", role: .cancel) { places.notice = nil }
            } message: { notice in
                // Verbatim: a title or a group's name is not Markdown.
                Text(verbatim: String(localized: PlaceMessage.text(notice)))
            }
            .askAgain(while: places.notice != nil, $dropped)
    }
}

/// Restore and Move for one item of the vault.
@MainActor
struct PlaceActions {
    let places: PlacesModel
    let object: DatabaseObject
    /// Inside the recycle bin (`Database.canRestore`).
    let isRestorable: Bool

    /// False when the item's identifier is not its own: the screens say why.
    var isOffered: Bool { places.unlock.hasOwnIdentifier(object.uuid) }
    var isSaving: Bool { places.unlock.isSaving }
    func restore() { places.restore(object) }
    func move() { places.startMove(object) }
}

/// "Restore" (in the bin only) and "Move…", for a row's menu and its swipe.
struct PlaceButtons: View {
    let actions: PlaceActions

    var body: some View {
        if actions.isOffered {
            Group {
                if actions.isRestorable {
                    Button("Restore", systemImage: KadbixSymbol.restore.name, action: actions.restore)
                }
                Button("Move…", systemImage: KadbixSymbol.move.name, action: actions.move)
            }
            .disabled(actions.isSaving)
        }
    }
}
