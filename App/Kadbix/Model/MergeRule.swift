// SPDX-License-Identifier: MPL-2.0
import Foundation

/// What Kadbix does when two versions of a vault disagree, told in Settings and from the merge screen (#387). **To change a rule**:
/// change its text here and in `Localizable.xcstrings`. The tests that prove each one are in docs/lots/LOT-016-merge-engine.md,
/// "Rules told to the user"; `MergeRuleTests` fails when a rule has none.
enum MergeRule: String, CaseIterable, Identifiable, Sendable {
    case oneVersion, bothVersions, fullHistory, noHistory, deleted, recycled, twoBins, removedHistory, newKey, automatic

    var id: String { rawValue }

    /// Above the rules. Its second sentence holds for every merge that waits, and goes with #398.
    static let intro: LocalizedStringResource = """
        When another app or device changed the file of a vault while you were editing it, Kadbix merges the two versions. If the vault \
        locks while the merge waits for you, your unsaved changes are lost.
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
            Kadbix takes the change, even a deletion. It asks you only if it cannot tell which version is newer, for example when a \
            storage service brought back an older copy.
            """
        // No screen opens a history yet (#205): this is the one place that says so.
        case .bothVersions: """
            You choose the version to keep, as a whole; Kadbix suggests the latest, or the one on this device if both changed in the \
            same second. The other version of an entry goes to its history, which Kadbix has no screen to open yet.
            """
        case .fullHistory: """
            The version of an entry that you did not keep goes there all the same, but the next change to that entry, or a merge on \
            another device, can remove it.
            """
        // No screen opens a backup yet (#40): this text changes with it.
        case .noHistory: """
            They have no history: the version you do not keep is lost or, if it was the one in the file, stays for a time in a backup \
            that Kadbix has no screen to open yet. For some parts, such as icons or encryption settings, the merge screen only says \
            that they differ.
            """
        case .deleted: """
            Kadbix suggests keeping it, whatever the dates. If you delete it, it goes to the recycle bin, or is gone for good if the \
            bin is off; a group stays as long as something in it is kept.
            """
        case .recycled: "Kadbix suggests taking it out of the recycle bin. Its changes are kept either way."
        case .twoBins: "The older bin goes inside the newer one, with what it holds."
        case .removedHistory: "If only one device removed it, the merge brings it back, within the history limits of the vault."
        case .newKey: "Kadbix asks you for the one the file has now, and the merged vault keeps it, whatever the dates."
        case .automatic: """
            Off until you turn it on for a vault. Kadbix then merges and saves on its own, with a short summary, unless there is a \
            conflict: then it saves nothing until you answer.
            """
        }
    }
}
