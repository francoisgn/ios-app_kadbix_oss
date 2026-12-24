// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit

/// What is said of a restore, of a move and of a delete (#213, #299). Names are data: show these texts with `Text(verbatim:)`.
enum PlaceMessage {
    static func title(_ notice: PlaceNotice) -> LocalizedStringResource {
        switch notice {
        case .restored: "Restored"
        case .recycled: "Moved to the Recycle Bin"
        case .refused: "Nothing Was Changed"
        }
    }

    static func text(_ notice: PlaceNotice) -> LocalizedStringResource {
        switch notice {
        // Not "its original group": an item restored out of a deleted group goes where it was before that one.
        case .restored(let name, let group, nil):
            "“\(name)” is now in “\(group)”."
        case .restored(let name, let group, .missing?):
            "“\(name)” is now in the top group, “\(group)”: the group it was in before is not known or no longer exists."
        case .restored(let name, let group, .inRecycleBin?):
            "“\(name)” is now in the top group, “\(group)”: the group it was in before is in the recycle bin."
        case .restored(let name, let group, .repeatedUUID?):
            """
            “\(name)” is now in the top group, “\(group)”: the group it was in before, or a group above it, shares its identifier \
            with another group.
            """
        case .recycled(let name, 0, 0):
            "“\(name)” is now in the recycle bin. You can restore it from there."
        case .recycled(let name, let entries, let groups):
            """
            “\(name)” is now in the recycle bin with what it holds (\(count(entries: entries, groups: groups))). \
            You can restore it from there.
            """
        case .refused(let refusal):
            reason(refusal)
        }
    }

    static func reason(_ refusal: PlaceRefusal) -> LocalizedStringResource {
        if let text = destinationReason(refusal) ?? deletionReason(refusal) { return text }
        return switch refusal {
        case .saving: "The vault is being saved. Try again once it is done."
        case .gone: "This item is no longer in the vault."
        case .topGroup: "The top group holds the whole vault: it cannot be moved or deleted."
        case .recycleBin: "The recycle bin cannot be moved or deleted."
        case .intoItself: "A group cannot go into itself or into a group that it holds."
        case .sharedIdentifier: "This item, or a group above it, shares its identifier with another item: it cannot be changed here."
        case .notInBin: "This item is not in the recycle bin."
        case .destinationGone, .destinationInBin, .destinationShared, .alreadyThere, .holdsBin, .holdsShared, .binShared, .binEmpty,
             .other:
            "The change could not be applied."
        }
    }

    /// What is wrong with the group chosen; nil: it is not the group.
    private static func destinationReason(_ refusal: PlaceRefusal) -> LocalizedStringResource? {
        switch refusal {
        case .destinationGone: "The group you chose is no longer in the vault. Choose another one."
        case .destinationInBin: "The group you chose is in the recycle bin. Choose another one."
        case .destinationShared: "This group, or one above it, shares its identifier with another group: nothing can be moved there."
        case .alreadyThere: "This item is already in this group."
        default: nil
        }
    }

    /// Under a group that cannot be chosen.
    static func caption(_ refusal: MoveDestination.Refusal) -> LocalizedStringResource {
        switch refusal {
        case .current: "Current group"
        case .itself: "The group being moved"
        case .insideItself: "Inside the group being moved"
        case .repeatedUUID: "This group, or one above it, shares its identifier with another group"
        }
    }

    /// Above the list of groups.
    static func prompt(_ name: String?) -> LocalizedStringResource {
        if let name { return "Move “\(name)” to:" }
        return "Create the new entry in:"
    }

    /// VoiceOver, once the picker closed.
    static func moved(to group: String) -> LocalizedStringResource { "Moved to “\(group)”" }

    /// VoiceOver: two groups may have one name.
    static func inside(_ parent: String) -> LocalizedStringResource { "In “\(parent)”" }
}
