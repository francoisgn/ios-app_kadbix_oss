// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit

/// Why a move, a restore or a delete did not happen (#213, #299); the vault is unchanged. Each one has its words in `PlaceMessage`.
enum PlaceRefusal: Error, Equatable, CaseIterable, Sendable {
    /// The vault is being saved: nothing changes until its file is written and checked.
    case saving
    /// The entry or the group is no longer in the vault, or the vault locked.
    case gone
    case destinationGone
    /// Moving there would be deleting.
    case destinationInBin
    /// The destination's identifier is not its own (`Database.uneditableUUIDs`): the object could land elsewhere.
    case destinationShared
    case alreadyThere
    case topGroup
    case recycleBin
    /// The recycle bin is in this group, and cannot go into itself.
    case holdsBin
    case intoItself
    /// Its identifier is not its own: another object could move instead.
    case sharedIdentifier
    /// It would go for good with an item whose identifier is not its own, which the user cannot have seen for what it is.
    case holdsShared
    /// Another group has the recycle bin's identifier.
    case binShared
    case binEmpty
    case notInBin
    case other

    /// What the engine refused about `object`.
    init(_ error: DatabaseEditError, about object: DatabaseObject) {
        self = switch error {
        case .unknownEntry: .gone
        case .unknownGroup(let uuid): object == .group(uuid) ? .gone : .destinationGone
        case .rootGroup: .topGroup
        case .recycleBin: .recycleBin
        case .intoOwnSubtree: .intoItself
        case .notInRecycleBin: .notInBin
        // Only the root, when a restore has no other place left.
        case .uuidInUse: .destinationShared
        case .zeroUUID, .historyIndex: .other
        }
    }

    /// What the engine would not delete.
    init(_ refusal: DeletionRefusal) {
        self = switch refusal {
        case .missing: .gone
        case .topGroup: .topGroup
        case .recycleBin: .recycleBin
        case .holdsRecycleBin: .holdsBin
        case .repeatedUUID: .sharedIdentifier
        case .repeatedUUIDInside: .holdsShared
        case .repeatedBin: .binShared
        }
    }

    /// What is wrong with a destination.
    init(_ problem: DestinationProblem) {
        self = switch problem {
        case .missing: .destinationGone
        case .inRecycleBin: .destinationInBin
        case .repeatedUUID: .destinationShared
        }
    }

    /// What the group picker says of a group that cannot be chosen.
    init(_ refusal: MoveDestination.Refusal) {
        self = switch refusal {
        case .current: .alreadyThere
        case .itself, .insideItself: .intoItself
        case .repeatedUUID: .destinationShared
        }
    }
}

/// Moving, restoring and deleting in the open vault, in memory, as every edit (LOT-040): the engine's own operations.
extension UnlockModel {
    /// Why the object cannot move, whatever the destination; nil: it can.
    func moveRefusal(_ object: DatabaseObject) -> PlaceRefusal? {
        guard let database else { return .gone }
        guard !isSaving else { return .saving }
        do throws(DatabaseEditError) {
            try database.checkMovable(object)
        } catch {
            return PlaceRefusal(error, about: object)
        }
        return hasOwnIdentifier(object.uuid) ? nil : .sharedIdentifier
    }

    /// Moves an entry or a group to another group.
    func move(_ object: DatabaseObject, to group: UUID, now: Date = .now) throws(PlaceRefusal) {
        if let refusal = moveRefusal(object) { throw refusal }
        guard var copy = database else { throw .gone }
        if let problem = copy.destinationProblem(group) { throw PlaceRefusal(problem) }
        let moved: Bool
        do throws(DatabaseEditError) {
            moved = try copy.move(object, to: group, now: KDBXTimestamp(now))
        } catch {
            throw PlaceRefusal(error, about: object)
        }
        guard moved else { throw .alreadyThere }
        commit(copy)
    }

    /// Restores an entry or a group from the recycle bin; returns where it went (`Database.restore`).
    @discardableResult
    func restore(_ object: DatabaseObject, now: Date = .now) throws(PlaceRefusal) -> RestoredPlace {
        guard var copy = database else { throw .gone }
        guard !isSaving else { throw .saving }
        guard hasOwnIdentifier(object.uuid) else { throw .sharedIdentifier }
        let place: RestoredPlace
        do throws(DatabaseEditError) {
            place = try copy.restore(object, now: KDBXTimestamp(now))
        } catch {
            throw PlaceRefusal(error, about: object)
        }
        commit(copy)
        return place
    }

    /// What deleting the target would do now, and to how much (`Database.deletion`).
    func deletion(of target: DeletionTarget) throws(PlaceRefusal) -> Deletion {
        guard let database else { throw .gone }
        guard !isSaving else { throw .saving }
        let deletion: Deletion
        do throws(DeletionRefusal) {
            deletion = try database.deletion(of: target)
        } catch {
            throw PlaceRefusal(error)
        }
        if target == .binContents, deletion.entries == 0, deletion.groups == 0 { throw .binEmpty }
        return deletion
    }

    /// Deletes the target, in memory: to the recycle bin, or for good. The caller asked first when it is for good.
    @discardableResult
    func delete(_ target: DeletionTarget, now: Date = .now) throws(PlaceRefusal) -> Deletion {
        let deletion = try deletion(of: target)
        guard var copy = database else { throw .gone }
        do throws(DeletionRefusal) {
            try copy.delete(target, recycleBinName: String(localized: "Recycle Bin"), now: KDBXTimestamp(now))
        } catch {
            throw PlaceRefusal(error)
        }
        commit(copy)
        return deletion
    }

    /// The name of an entry or a group of the open vault, as the screens show it.
    func name(of object: DatabaseObject) -> String {
        switch object {
        case .entry(let uuid): Self.shownName(database?.entry(uuid)?.field("Title")?.value.text)
        case .group(let uuid): Self.shownName(database?.group(uuid)?.name)
        }
    }

    /// A title or a group's name on screen: never blank.
    static func shownName(_ stored: String?) -> String {
        guard let stored, !stored.isEmpty else { return String(localized: "Untitled") }
        return stored
    }
}
