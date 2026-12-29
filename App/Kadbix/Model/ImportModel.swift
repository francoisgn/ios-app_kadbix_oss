// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit
import Observation
import UniformTypeIdentifiers

/// Import into the open vault (#252, epic #239): the toolbar's button, the question about unsaved changes, the file picker,
/// then one `ImportFlow` as a sheet. The session holds it and closes it on lock.
@MainActor
@Observable
final class ImportModel {
    /// Why nothing can be imported now.
    enum Unavailable: CaseIterable, Sendable {
        /// The vault is being saved.
        case saving
        /// Saving cannot work: a format Kadbix does not write, or a last save that the next one would fail like.
        case cannotSave
        /// The top group cannot be edited (its identifier is not its own), or no vault is open.
        case notEditable
    }

    /// The formats whose import is merged: KDBX only. The system has no type for it, so the type is the one of the file
    /// name extension; what the file holds is checked by the open.
    static let fileTypes: [UTType] = [UTType(filenameExtension: "kdbx") ?? .data]

    let unlock: UnlockModel
    /// The file picker is up for an import. The app has one picker, in RootView: on iOS 26.5 a second one below it never shows.
    var isPicking = false {
        didSet { if isPicking { ownsPicker = true } }
    }
    /// The picker's answer is for an import. It stays true once the picker closed, since the answer comes then; another use of
    /// the picker takes it back.
    var ownsPicker = false
    /// "Save your changes first?" is up.
    var askingToSave = false
    /// The import on screen. However it goes away, its source is closed and its password forgotten.
    var flow: ImportFlow? {
        didSet { if oldValue !== flow { oldValue?.close() } }
    }
    /// The open of the vault that Import was tapped in; nil once that vault was locked or left. What the user answers later (the
    /// question, the file) is for that vault as it was shown then, never for another one, nor for it shown again (#300).
    @ObservationIgnored private var askedIn: Int?
    /// The save asked before the import (tests await it).
    @ObservationIgnored private(set) var savingFirst: Task<Void, Never>?
    /// Saves the open vault, from the session.
    @ObservationIgnored var save: ImportFlow.Save = { .nothingToSave }
    /// Whether a file is the open vault's own, from the session.
    @ObservationIgnored var isOpenVault: @MainActor (URL) -> Bool = { _ in false }
    /// What VoiceOver is told, from the session.
    @ObservationIgnored var announce: @MainActor (String) -> Void = { _ in }
    /// Opens the source, and reads the vault again after the save. Tests play both.
    @ObservationIgnored var openSource: UnlockModel.Opener = UnlockModel.openFile
    @ObservationIgnored var readBack: ImportFlow.ReadBack = ImportFlow.read

    init(unlock: UnlockModel) {
        self.unlock = unlock
    }

    var unavailable: Unavailable? {
        guard let root = unlock.database?.root.uuid else { return .notEditable }
        if unlock.isSaving { return .saving }
        if !unlock.saveCanWork { return .cannotSave }
        return unlock.hasOwnIdentifier(root) ? nil : .notEditable
    }

    /// "Import": never on top of unsaved changes (#252), so that a save that fails can put the vault back.
    func start() {
        guard unavailable == nil else { return }
        askedIn = unlock.opens
        if unlock.hasUnsavedChanges { askingToSave = true } else { isPicking = true }
    }

    /// "Save and Continue". A save that does not land has its own alert, and the import does not start.
    func saveFirst() {
        guard isStillAsked else { return }
        savingFirst = Task {
            guard case .saved = await save(), !Task.isCancelled else { return }
            // The picker is dropped when it is asked for while the question still goes away.
            await AlertsOnScreen.gone()
            guard isStillAsked, unavailable == nil, !unlock.hasUnsavedChanges else { return }
            isPicking = true
        }
    }

    private var isStillAsked: Bool { askedIn.map(unlock.isOpen) == true }

    /// The picker returned a file.
    func picked(_ url: URL) {
        guard isStillAsked else { return }
        let flow = ImportFlow(file: url, isOpenVault: isOpenVault(url), parent: self)
        self.flow = flow
    }

    /// The vault locked, or is no longer on screen: nothing of an import stays. A save under way goes on, with the whole
    /// import in it.
    func close() {
        askedIn = nil
        savingFirst?.cancel()
        savingFirst = nil
        isPicking = false
        askingToSave = false
        flow = nil
    }

    /// The app left the screen.
    func appLeft() {
        flow?.appLeft()
    }
}
