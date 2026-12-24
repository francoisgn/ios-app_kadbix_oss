// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit

/// What is asked before a delete that cannot be undone, and why something is not deleted (#299). Names are data: show these
/// texts with `Text(verbatim:)`.
extension PlaceMessage {
    /// Why it is not deleted; nil: a reason that a move or a restore has too.
    static func deletionReason(_ refusal: PlaceRefusal) -> LocalizedStringResource? {
        switch refusal {
        case .holdsBin: "This group holds the recycle bin: it cannot be deleted."
        case .holdsShared:
            """
            It holds an item that shares its identifier with another item: Kadbix cannot tell them apart, so it does not delete \
            it for good.
            """
        case .binShared:
            """
            The recycle bin, or a group above it, shares its identifier with another group: nothing can be deleted into it or \
            from it.
            """
        case .binEmpty: "The recycle bin is empty."
        default: nil
        }
    }

    static func title(_ question: DeletionQuestion) -> LocalizedStringResource {
        question.target == .binContents ? "Empty the Recycle Bin?" : "Delete for Good?"
    }

    /// The button that does it. Short: at the largest text sizes the buttons leave little room for the message.
    static func action(_ question: DeletionQuestion) -> LocalizedStringResource {
        question.target == .binContents ? "Empty Recycle Bin" : "Delete"
    }

    /// What is lost, how much of it, and why it does not go to the recycle bin when the user could expect it to.
    static func text(_ question: DeletionQuestion) -> String {
        let why: LocalizedStringResource? = question.deletion.isInBin ? nil : binIsOff
        return [loss(question), why].compactMap(\.self).map { String(localized: $0) }.joined(separator: " ")
    }

    static let binIsOff: LocalizedStringResource = "The recycle bin of this vault is turned off."

    static func loss(_ question: DeletionQuestion) -> LocalizedStringResource {
        let deletion = question.deletion, name = question.name
        let content = count(entries: deletion.entries, groups: deletion.groups)
        return switch question.target {
        case .binContents:
            "What it holds (\(content)) will be deleted for good. This cannot be undone."
        case .object(.entry):
            "“\(name)” will be deleted for good, with its history and its attached files. This cannot be undone."
        case .object(.group) where deletion.entries == 0 && deletion.groups == 0:
            "“\(name)” is an empty group. It will be deleted for good. This cannot be undone."
        case .object(.group):
            "“\(name)” and what it holds (\(content)) will be deleted for good. This cannot be undone."
        }
    }

    /// "3 entries, 1 group", without what there is none of.
    static func count(entries: Int, groups: Int) -> String {
        var parts: [String] = []
        if entries == 1 { parts.append(String(localized: "1 entry")) }
        if entries > 1 { parts.append(String(localized: "\(entries.formatted()) entries")) }
        if groups == 1 { parts.append(String(localized: "1 group")) }
        if groups > 1 { parts.append(String(localized: "\(groups.formatted()) groups")) }
        return parts.joined(separator: ", ")
    }

    /// VoiceOver, once it is done.
    static func deleted(_ question: DeletionQuestion) -> LocalizedStringResource {
        question.target == .binContents ? "Recycle bin emptied" : "“\(question.name)” was deleted"
    }
}
