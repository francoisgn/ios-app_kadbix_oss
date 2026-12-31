// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit
import Observation

/// The merge of the open vault with its file (LOT-042, #41): one `MergeFlow` as a sheet, opened by a save that met another version of
/// the file. The session holds it and closes it on lock.
@MainActor
@Observable
final class MergeModel {
    typealias Save = @MainActor (MergedVault) async -> UnlockModel.SaveOutcome

    let unlock: UnlockModel
    /// The merge on screen. However it goes away, what it read is dropped.
    var flow: MergeFlow? {
        didSet { if oldValue !== flow { oldValue?.close() } }
    }
    /// Saves a merge in place of the open vault, from the session.
    @ObservationIgnored var save: Save = { _ in .nothingToSave }
    /// What VoiceOver is told, from the session.
    @ObservationIgnored var announce: @MainActor (String) -> Void = { _ in }
    /// The vault was saved with the key typed here; its key file, if any.
    @ObservationIgnored var keyChanged: @MainActor (URL?) -> Void = { _ in }
    /// Opens the file with a typed key. Tests play it.
    @ObservationIgnored var openFile: UnlockModel.Opener = UnlockModel.openFile

    init(unlock: UnlockModel) {
        self.unlock = unlock
    }

    /// A new merge of the open vault with its file, in place of one that would still be there: SwiftUI can have dropped its sheet.
    /// While the app is not on screen it waits: it would hold the file while iOS suspends the app. False: no vault is open.
    func open() -> Bool {
        guard let new = MergeFlow(parent: self) else { return false }
        flow = new
        if !unlock.isInBackground { new.start() }
        return true
    }

    func close() { flow = nil }

    /// The app leaves the screen: nothing typed stays.
    func appLeft() { flow?.password = "" }
}
