// SPDX-License-Identifier: MPL-2.0
import Foundation

/// What Kadbix does when two versions of a vault disagree, told in Settings and from the merge screen (#387). **To change a rule**:
/// change its text here and in `Localizable.xcstrings`. The tests that prove each one are in docs/lots/LOT-016-merge-engine.md,
/// "Rules told to the user"; `MergeRuleTests` fails when a rule has none.
enum MergeRule: String, CaseIterable, Identifiable, Sendable {
    case oneVersion, bothVersions, fullHistory, noHistory, deleted, recycled, twoBins, removedHistory, newKey, automatic

    var id: String { rawValue }

    /// Above the rules.
    static let intro: LocalizedStringResource = """
        When another app or device changed the file of a vault while you were editing it, Kadbix merges the two versions. Here is \
        what it does when they disagree.
        """

    var title: LocalizedStringResource {
        switch self {
        case .oneVersion: "Changed in one version only"
        case .bothVersions: "Changed in both versions"
        case .fullHistory: "History full or turned off"
        case .noHistory: "Groups and settings"
        case .deleted: "Deleted in one version, changed in the other"
        case .recycled: "In the recycle bin in one version, edited in the other"
        case .twoBins: "A recycle bin made in each version"
        case .removedHistory: "Older version removed from a history"
        case .newKey: "Another password or key file"
        case .automatic: "Always Merge Automatically"
        }
    }

    var text: LocalizedStringResource {
        switch self {
        case .oneVersion: """
            Kadbix takes the change, even when it is a deletion. It asks you only if it cannot tell which version is newer, for \
            example when a storage service brought back an older copy of the file.
            """
        case .bothVersions: """
            You choose the version to keep, as a whole. Kadbix suggests the latest one, or the one on this device if both were changed \
            in the same second. The other version of an entry goes to its history.
            """
        case .fullHistory: """
            The version of an entry that you did not keep goes to its history all the same. It can then be removed by the next change \
            to that entry, or by a merge on another device.
            """
        // No screen opens a backup yet (#40): this text changes with it.
        case .noHistory: """
            They have no history. The merge screen says what differs before you choose. If you keep the version on this device, the \
            other one stays for a time in the backup of the file, which Kadbix has no screen to open yet. If you keep the version in \
            the file, the one on this device is lost.
            """
        case .deleted: """
            Kadbix suggests keeping it, whatever the dates. If you choose to delete it, it goes to the recycle bin, or is deleted for \
            good when the bin is off. A group stays as long as something in it is kept.
            """
        case .recycled: "Kadbix suggests taking it out of the recycle bin. Its changes are kept either way."
        case .twoBins: "The merged vault has one recycle bin: the older bin goes inside the newer one, with what it holds."
        case .removedHistory: """
            If it was removed on one device only, the merge brings it back, as long as the history limits of the vault leave room for it.
            """
        case .newKey: """
            If the file now has another password or key file, Kadbix asks you for it. The merged vault keeps the one of the file, \
            whatever the dates: the old one does not come back.
            """
        // The loss at a lock goes with #398, and the end of this text too.
        case .automatic: """
            Off until you turn it on for a vault. If there is no conflict, Kadbix then merges and saves on its own, and shows a short \
            summary. If there is one, it saves nothing and asks you; your changes are lost if the vault locks before you answer.
            """
        }
    }
}
