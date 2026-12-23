// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit
import Observation

/// What the user is told after a restore or a delete, or when a move, a restore or a delete did not happen (#213, #299).
enum PlaceNotice: Equatable, Sendable {
    /// Restored: the item's name and its group's. `fallback`: why that is the top group and not the group the file names
    /// (`RestoredPlace`); nil: it is that group.
    case restored(name: String, group: String, fallback: DestinationProblem?)
    /// In the recycle bin now, with this many entries and groups inside it (none for an entry).
    case recycled(name: String, entries: Int, groups: Int)
    case refused(PlaceRefusal)

    /// Restores the object in the open vault, and says where it went: whatever screen asks, the place is told.
    @MainActor
    init(restoring object: DatabaseObject, in unlock: UnlockModel, now: Date = .now) throws(PlaceRefusal) {
        let name = unlock.name(of: object)
        let place = try unlock.restore(object, now: now)
        self = .restored(name: name, group: unlock.name(of: .group(place.group)), fallback: place.fallback)
    }
}

/// What is asked before a delete that cannot be undone.
struct DeletionQuestion: Equatable, Sendable {
    let target: DeletionTarget
    /// The item's name; not shown for the bin's contents.
    let name: String
    let deletion: Deletion
    /// The open it is about (`UnlockModel.opens`): an answer that comes after a lock is to no vault.
    let open: Int
}

/// Restore, Move and Delete of the open vault's screens (#213, #299): the group picker or the question while it is up, and
/// what to say. The session holds it and closes it on lock.
@MainActor
@Observable
final class PlacesModel {
    let unlock: UnlockModel
    /// The group picker, while it is up.
    var picker: GroupPickerModel?
    /// "Delete for Good?", while it is up.
    var question: DeletionQuestion?
    private(set) var notice: PlaceNotice?
    /// What VoiceOver is told, from the session.
    @ObservationIgnored var announce: @MainActor (String) -> Void = { _ in }
    /// Something was deleted: the session leaves its screen.
    @ObservationIgnored var deleted: @MainActor (DeletionTarget) -> Void = { _ in }
    /// What waits for the question to leave the screen (tests await it).
    @ObservationIgnored private(set) var next: Task<Void, Never>?

    init(unlock: UnlockModel) {
        self.unlock = unlock
    }

    /// The only way to put a message up. It names things of a vault, so it is dropped unless the vault it is about is still
    /// open: not on a locked vault, not over another one (#300). `open`: the open it is about (`UnlockModel.opens`), when what
    /// says it could have waited; nil: the vault that is open now.
    func say(_ notice: PlaceNotice, of open: Int? = nil) {
        guard unlock.isOpen(open ?? unlock.opens) else { return }
        self.notice = notice
    }

    func noticeRead() {
        notice = nil
    }

    /// "Move…": the group picker, or why the object stays.
    func startMove(_ object: DatabaseObject) {
        if let refusal = unlock.moveRefusal(object) { return say(.refused(refusal)) }
        picker = GroupPickerModel(name: unlock.name(of: object), object: object, unlock: unlock) { [weak self] group throws(PlaceRefusal) in
            guard let self else { throw .gone }
            try unlock.move(object, to: group.group)
            announce(String(localized: PlaceMessage.moved(to: UnlockModel.shownName(group.name))))
        }
    }

    /// "Restore". The place is always said: it may not be the one the user expects.
    func restore(_ object: DatabaseObject) {
        do throws(PlaceRefusal) {
            say(try PlaceNotice(restoring: object, in: unlock))
        } catch {
            say(.refused(error))
        }
    }

    /// "Delete" and "Empty Recycle Bin": done at once when it goes to the bin, and said; asked first when it is for good.
    func startDelete(_ target: DeletionTarget) {
        do throws(PlaceRefusal) {
            let deletion = try unlock.deletion(of: target)
            let name = if case .object(let object) = target { unlock.name(of: object) } else { "" }
            guard deletion.outcome == .recycled else {
                question = DeletionQuestion(target: target, name: name, deletion: deletion, open: unlock.opens)
                return
            }
            try unlock.delete(target)
            deleted(target)
            // An entry alone: nothing to count.
            let isGroup = if case .object(.group) = target { true } else { false }
            say(.recycled(name: name, entries: isGroup ? deletion.entries : 0, groups: deletion.groups))
        } catch {
            say(.refused(error))
        }
    }

    /// "Delete for Good", in answer to the question.
    func deleteForGood(_ asked: DeletionQuestion) {
        question = nil
        guard unlock.isOpen(asked.open) else { return }
        do throws(PlaceRefusal) {
            // The answer is to what was asked, and to nothing more.
            guard try unlock.deletion(of: asked.target) == asked.deletion else {
                return afterQuestion(asked) { $0.startDelete(asked.target) }
            }
            try unlock.delete(asked.target)
            deleted(asked.target)
            announce(String(localized: PlaceMessage.deleted(asked)))
        } catch {
            afterQuestion(asked) { $0.say(.refused(error)) }
        }
    }

    /// Once the question has left the screen: another alert asked for before that would be dropped (review of #298). Not when the
    /// vault locked meanwhile.
    private func afterQuestion(_ asked: DeletionQuestion, _ action: @escaping @MainActor (PlacesModel) -> Void) {
        next = Task { [weak self] in
            await AlertsOnScreen.gone()
            guard let self, unlock.isOpen(asked.open) else { return }
            action(self)
        }
    }

    /// The vault locked: nothing of it stays on screen.
    func close() {
        picker = nil
        question = nil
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
