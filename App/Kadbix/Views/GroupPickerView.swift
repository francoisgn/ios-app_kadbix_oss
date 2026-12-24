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

/// The group picker's sheet, the question before a delete for good, and what is said of a restore, a move or a delete,
/// over whichever screen of the vault asked for it.
struct PlacesPresentation: ViewModifier {
    @Bindable var places: PlacesModel
    /// The titles, kept while the alert goes away: they do not change under the user's eyes. Not the message or the question
    /// itself, which names an item and would outlive a lock here (review of #316).
    @State private var noticeTitle: LocalizedStringResource?
    @State private var questionTitle: LocalizedStringResource?
    /// SwiftUI dropped the message, or the question, that was asked for (`askAgain`).
    @State private var dropped = false
    @State private var questionDropped = false

    func body(content: Content) -> some View {
        content
            .sheet(item: $places.picker) { picker in
                NavigationStack { GroupPickerView(model: picker) { _ in places.picker = nil } }
            }
            .onChange(of: places.notice, initial: true) { if let notice = places.notice { noticeTitle = PlaceMessage.title(notice) } }
            .alert(
                Text(places.notice.map(PlaceMessage.title) ?? noticeTitle ?? PlaceMessage.title(.refused(.other))),
                isPresented: Binding(get: { places.notice != nil }, set: { if !$0 { places.noticeRead() } }).unless($dropped),
                presenting: places.notice
            ) { _ in
                Button("OK", role: .cancel) { places.noticeRead() }
            } message: { notice in
                // Verbatim: a title or a group's name is not Markdown.
                Text(verbatim: String(localized: PlaceMessage.text(notice)))
            }
            .askAgain(while: places.notice != nil, $dropped)
            .onChange(of: places.question, initial: true) {
                if let question = places.question { questionTitle = PlaceMessage.title(question) }
            }
            // Not a confirmation dialog: it crashed at the largest text size (#295). An alert scrolls.
            .alert(
                Text(places.question.map(PlaceMessage.title) ?? questionTitle ?? "Delete for Good?"),
                isPresented: Binding(get: { places.question != nil }, set: { if !$0 { places.question = nil } }).unless($questionDropped),
                presenting: places.question
            ) { question in
                Button(role: .destructive) { places.deleteForGood(question) } label: { Text(PlaceMessage.action(question)) }
                Button("Cancel", role: .cancel) { places.question = nil }
            } message: { question in
                Text(verbatim: PlaceMessage.text(question))
            }
            .askAgain(while: places.question != nil, $questionDropped)
    }
}

/// Restore, Move and Delete for one item of the vault.
@MainActor
struct PlaceActions {
    let places: PlacesModel
    let object: DatabaseObject
    /// Inside the recycle bin (`Database.canRestore`).
    let isRestorable: Bool
    /// The group that is the recycle bin, on or off (`Database.recycleBinGroup`).
    var recycleBin: UUID?

    /// False when the item's identifier is not its own: the screens say why.
    var isOffered: Bool { places.unlock.hasOwnIdentifier(object.uuid) }
    var isSaving: Bool { places.unlock.isSaving }
    /// The item is the recycle bin, turned off and listed as any group: it is emptied, not deleted, and it does not move.
    var isBin: Bool { recycleBin.map { object == .group($0) } ?? false }
    var canMove: Bool { !isBin }
    func restore() { places.restore(object) }
    func move() { places.startMove(object) }
    func delete() { places.startDelete(.object(object)) }
}

/// "Restore" (in the bin only), "Move…" and "Delete", for a row's menu and its swipe.
struct PlaceButtons: View {
    let actions: PlaceActions
    var isSwipe = false

    var body: some View {
        if actions.isOffered {
            Group {
                // The outer edge of a swipe is for deleting, as in Apple Mail; in a menu it comes last.
                if isSwipe { delete }
                if actions.isRestorable {
                    Button("Restore", systemImage: KadbixSymbol.restore.name, action: actions.restore)
                }
                if actions.canMove {
                    Button("Move…", systemImage: KadbixSymbol.move.name, action: actions.move)
                }
                if !isSwipe { delete }
            }
            .tint(isSwipe ? SwipeTint.action : nil)
            .disabled(actions.isSaving)
        }
    }

    @ViewBuilder private var delete: some View {
        if actions.isBin {
            EmptyBinButton(places: actions.places, isSwipe: isSwipe)
            // Why it has neither Move nor Delete, as in the menu of a bin that is on.
            if !isSwipe { Text(PlaceMessage.reason(.recycleBin)) }
        } else {
            // No destructive role in a swipe: the list would take the row away at once, before the question is answered.
            Button("Delete", systemImage: KadbixSymbol.delete.name, role: isSwipe ? nil : .destructive, action: actions.delete)
                .tint(isSwipe ? SwipeTint.delete : nil)
        }
    }
}

/// "Empty Recycle Bin", for the bin's menu and its swipe.
struct EmptyBinButton: View {
    let places: PlacesModel
    var isSwipe = false

    var body: some View {
        Button("Empty Recycle Bin", systemImage: KadbixSymbol.delete.name, role: isSwipe ? nil : .destructive) {
            places.startDelete(.binContents)
        }
        .tint(isSwipe ? SwipeTint.delete : nil)
        .disabled(places.unlock.isSaving)
    }
}
