// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit

/// What the user is told of a merge (LOT-042, #41). The rules are texts of their own (`rule`), for a page that explains them (#387).
enum MergeMessage {
    static let title: LocalizedStringResource = "Merge Changes"
    static let intro: LocalizedStringResource = """
        The file of this vault was changed by another app or device while you were editing it. Here is what differs. Nothing \
        changes until you tap Merge and Save. Your changes are lost if the vault locks before that.
        """
    static let changedAgain: LocalizedStringResource = """
        The file changed again before the merge was saved. What you chose is kept; here is what is new. Your changes are lost if the \
        vault locks before you save the merge.
        """
    static let nothingNew: LocalizedStringResource = "The file holds nothing that this vault does not have. Your changes can be saved."
    /// Under "Always Merge Automatically".
    static let automatic: LocalizedStringResource = """
        When the file has changed, Kadbix merges it on its own and shows a short summary. If there is a conflict, it asks you \
        here. You can change this in My Vaults, in the menu of the vault.
        """
    /// Asking for the key of the file.
    static let locked: LocalizedStringResource = """
        The file now has another password or key file: another app or device changed it. Type the one of the file to compare the two \
        versions. The merged vault keeps it.
        """

    /// The two versions, as the screen calls them everywhere.
    static func side(_ side: MergeSide) -> LocalizedStringResource {
        switch side {
        case .mine: "On this device"
        case .theirs: "In the file"
        }
    }

    // MARK: Questions

    /// What a conflict is.
    static func kind(_ kind: MergeConflict.Kind) -> LocalizedStringResource {
        switch kind {
        case .edited: "Changed in both versions"
        case .moved: "Moved to two places"
        case .deletedBy(.mine): "Deleted on this device, kept in the file"
        case .deletedBy(.theirs): "Deleted in the file, kept on this device"
        case .recycledBy(.mine): "In the recycle bin on this device, changed in the file"
        case .recycledBy(.theirs): "In the recycle bin in the file, changed on this device"
        case .nested: "Moved into each other"
        }
    }

    /// What choosing a side does.
    static func choice(_ side: MergeSide, for kind: MergeConflict.Kind, place: String?) -> LocalizedStringResource {
        switch kind {
        case .edited:
            return side == .mine ? "Keep the version on this device" : "Keep the version in the file"
        case .moved, .nested:
            guard let place else { return side == .mine ? "Keep the place on this device" : "Keep the place in the file" }
            return "Put it in “\(place)”"
        case .deletedBy(let deleting): return side == deleting ? "Delete it" : "Keep it"
        case .recycledBy(let recycling): return side == recycling ? "Put it in the recycle bin" : "Keep it out of the recycle bin"
        }
    }

    /// What becomes of the version that is not kept (docs/lots/LOT-016-merge-engine.md, "Behaviour").
    static func rule(_ kind: MergeConflict.Kind, for item: MergeListing.ItemKind) -> LocalizedStringResource {
        switch kind {
        case .edited where item == .entry: "The other version goes to the history of the entry."
        case .edited: "Groups and settings have no history: the other version is not kept."
        case .moved: "Only the place is in question: what it holds is merged either way."
        case .nested: "The two moves would put these groups inside each other, so one of them is undone."
        case .deletedBy where item == .group:
            "A deleted group goes to the recycle bin when the bin is on. It stays as long as something in it is kept."
        case .deletedBy: "A deleted entry goes to the recycle bin when the bin is on. Otherwise it is deleted for good."
        case .recycledBy: "Its changes are kept either way."
        }
    }

    // MARK: Differences

    static func change(_ kind: MergeChange.Kind) -> LocalizedStringResource {
        switch kind {
        case .added: "Added"
        case .edited: "Edited"
        case .moved: "Moved"
        case .deleted: "Deleted"
        case .history: "Older versions added"
        }
    }

    static func difference(_ difference: MergeDifference) -> String {
        switch difference {
        case .name: String(localized: "Name")
        case .notes: String(localized: "Notes")
        case .field(let key): field(key)
        case .attachments: String(localized: "Attached files")
        case .icon: String(localized: "Icon")
        case .expiry: String(localized: "Expiry Date")
        case .tags: String(localized: "Tags")
        case .other: String(localized: "Other settings")
        }
    }

    private static func field(_ key: String) -> String {
        switch key {
        case "Title": String(localized: "Title")
        case "UserName": String(localized: "User Name")
        case "Password": String(localized: "Password")
        case "URL": String(localized: "URL")
        case "Notes": String(localized: "Notes")
        case let key where EntryDetail.isOTP(key): String(localized: "One-time code")
        default: key
        }
    }

    /// The name of an item: its own, or the setting's.
    static func name(_ item: MergeListing.Item) -> String {
        guard case .setting(let setting) = item.kind else { return item.name }
        return switch setting {
        case .name: String(localized: "Name of the vault")
        case .description: String(localized: "Description of the vault")
        case .defaultUserName: String(localized: "Default user name")
        case .recycleBin: String(localized: "Recycle Bin")
        case .entryTemplates: String(localized: "Group of the templates")
        case .general: String(localized: "History and protection settings")
        case .encryption: String(localized: "Encryption settings")
        case .customData(let key): String(localized: "Data of another app: \(key)")
        case .icon: String(localized: "Custom icon")
        }
    }

    /// "Edited: Password, Notes", then the other changes.
    static func text(_ change: MergeListing.Change) -> String {
        change.kinds.map { kind in
            let word = String(localized: Self.change(kind))
            guard kind == .edited, !change.differences.isEmpty else { return word }
            return String(localized: "\(word): \(names(change.differences))")
        }.formatted(.list(type: .and, width: .narrow))
    }

    /// Each once: the fields of one one-time code have one name.
    static func names(_ differences: [MergeDifference]) -> String {
        var seen = Set<String>()
        return differences.map(difference).filter { seen.insert($0).inserted }.formatted(.list(type: .and, width: .narrow))
    }

    // MARK: Failures and the report

    static func failure(_ failure: MergeFlow.Failure) -> LocalizedStringResource {
        switch failure {
        case .open(let error): error.message
        case .otherVault: "The file now holds another vault, not another version of this one. Nothing was written."
        case .save(let problem): SaveMessage.reason(problem)
        case .vaultChanged: "This vault changed during the merge. Nothing was written."
        }
    }

    /// Under each failure.
    static let editsKept: LocalizedStringResource =
        "This vault is as it was before the merge, with your changes. Do not count on them being in the file: copy by hand what matters."

    static func title(_ report: MergeReport) -> LocalizedStringResource {
        report.isAutomatic ? "Merged Automatically" : "Merged"
    }

    /// The lines of the report with something to say.
    static func lines(_ report: MergeReport) -> [(label: LocalizedStringResource, number: Int)] {
        let all: [(label: LocalizedStringResource, number: Int)] = [
            ("Entries added from the file", report.added), ("Entries updated from the file", report.updated),
            ("Entries moved as in the file", report.moved), ("Entries deleted as in the file", report.deleted),
            ("Other changes from the file", report.others), ("Conflicts you settled", report.settled)
        ]
        return all.filter { $0.number > 0 }
    }
}
