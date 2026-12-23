// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit
import Observation

/// What the user is told after a restore, or when a move or a restore did not happen (#213).
enum PlaceNotice: Equatable, Sendable {
    /// Restored: the item's name and its group's. `fallback`: why that is the top group and not the group the file names
    /// (`RestoredPlace`); nil: it is that group.
    case restored(name: String, group: String, fallback: DestinationProblem?)
    case refused(PlaceRefusal)

    /// Restores the object in the open vault, and says where it went: whatever screen asks, the place is told.
    @MainActor
    init(restoring object: DatabaseObject, in unlock: UnlockModel, now: Date = .now) throws(PlaceRefusal) {
        let name = unlock.name(of: object)
        let place = try unlock.restore(object, now: now)
        self = .restored(name: name, group: unlock.name(of: .group(place.group)), fallback: place.fallback)
    }
}

/// Restore and Move of the open vault's screens (#213): the group picker while it is up, and what to say. The session holds
/// it and closes it on lock.
@MainActor
@Observable
final class PlacesModel {
    let unlock: UnlockModel
    /// The group picker, while it is up.
    var picker: GroupPickerModel?
    var notice: PlaceNotice?
    /// What VoiceOver is told, from the session.
    @ObservationIgnored var announce: @MainActor (String) -> Void = { _ in }

    init(unlock: UnlockModel) {
        self.unlock = unlock
    }

    /// "Move…": the group picker, or why the object stays.
    func startMove(_ object: DatabaseObject) {
        if let refusal = unlock.moveRefusal(object) {
            notice = .refused(refusal)
            return
        }
        picker = GroupPickerModel(name: unlock.name(of: object), object: object, unlock: unlock) { [weak self] group throws(PlaceRefusal) in
            guard let self else { throw .gone }
            try unlock.move(object, to: group.group)
            announce(String(localized: PlaceMessage.moved(to: UnlockModel.shownName(group.name))))
        }
    }

    /// "Restore". The place is always said: it may not be the one the user expects.
    func restore(_ object: DatabaseObject) {
        do throws(PlaceRefusal) {
            notice = try PlaceNotice(restoring: object, in: unlock)
        } catch {
            notice = .refused(error)
        }
    }

    /// The vault locked: nothing of it stays on screen.
    func close() {
        picker = nil
        notice = nil
    }
}

/// The group picker: where an entry or a group moves to, or where a new entry goes.
@MainActor
@Observable
final class GroupPickerModel: Identifiable {
    /// What is being placed; nil: a new entry.
    let name: String?
    /// Every group but the recycle bin, those that cannot be chosen with the reason (`Database.moveDestinations`).
    let destinations: [MoveDestination]
    /// Why the choice did nothing; nil once read.
    var refusal: PlaceRefusal?
    private let unlock: UnlockModel
    private let place: (MoveDestination) throws(PlaceRefusal) -> Void

    init(
        name: String?, object: DatabaseObject?, unlock: UnlockModel,
        place: @escaping (MoveDestination) throws(PlaceRefusal) -> Void
    ) {
        self.name = name
        self.unlock = unlock
        self.place = place
        destinations = unlock.database?.moveDestinations(for: object) ?? []
    }

    /// No group can be chosen while the vault is being saved: leaving the app and coming back can start a save.
    var isSaving: Bool { unlock.isSaving }

    /// A group was tapped. Returns true when the picker closes.
    func choose(_ destination: MoveDestination) -> Bool {
        do throws(PlaceRefusal) {
            if let refusal = destination.refusal { throw PlaceRefusal(refusal) }
            try place(destination)
            return true
        } catch {
            refusal = error
            return false
        }
    }
}
