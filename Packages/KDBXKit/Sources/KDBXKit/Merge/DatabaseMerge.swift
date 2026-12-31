// SPDX-License-Identifier: MPL-2.0
import Foundation

// Merging two versions of one vault (LOT-016, #25; the screen is #41): the open one with unsaved edits, and its file as
// another device changed it. Sources: https://keepass.info/help/v2/sync.html ("Technical Details": last modification
// time, entry level, collisions kept in the history, histories merged without deletions), XSD `TDeletedObjects`,
// `TTimes/LocationChanged` and `Meta/*Changed`. What they do not say, and where Kadbix asks rather than lose an edit as
// KeePass does: KDBX-NOTES G35-G39 and docs/lots/LOT-016-merge-engine.md.

/// One of the two versions of the vault.
public enum MergeSide: Sendable, Hashable, CaseIterable {
    /// The open vault, with its unsaved edits.
    case mine
    /// The file, as changed elsewhere.
    case theirs

    /// The other version.
    public var other: MergeSide { self == .mine ? .theirs : .mine }
}

/// A part of the vault's settings that is merged as one.
public enum MergeSetting: Sendable, Hashable {
    case name, description, defaultUserName
    /// Whether the recycle bin is on, and which group it is.
    case recycleBin
    case entryTemplates
    /// The settings `Meta/SettingsChanged` dates: colour, history limits, maintenance, memory protection, master key reminders.
    case general
    /// Cipher, compression, KDF cost, public custom data: what `KDBXSaveSettings` holds.
    case encryption
    /// The vault's custom data item with this key (plugins).
    case customData(String)
    /// The custom icon with this UUID.
    case icon(UUID)
}

/// What a change or a conflict is about.
public enum MergeSubject: Sendable, Hashable {
    /// `occurrence` counts from 0, in document order, the objects of one kind that share the UUID: 0 but in a malformed
    /// file (KDBX-NOTES G4).
    case object(DatabaseObject, occurrence: Int)
    case setting(MergeSetting)

    /// The entry with this UUID.
    public static func entry(_ uuid: UUID) -> Self { .object(.entry(uuid), occurrence: 0) }
    /// The group with this UUID.
    public static func group(_ uuid: UUID) -> Self { .object(.group(uuid), occurrence: 0) }
}

/// Something the merged vault has and one of the two versions does not.
public struct MergeChange: Sendable, Hashable {
    /// What was done to the subject.
    public enum Kind: Sendable, Hashable, CaseIterable {
        case added, edited, moved, deleted
        /// Only its history got more versions.
        case history
    }

    public let subject: MergeSubject
    public let kind: Kind
    /// The version it comes from: `.theirs` changes the open vault, `.mine` changes the file.
    public let from: MergeSide
}

/// Names a conflict in the choices: one entry can be edited and moved on both sides.
public struct MergeConflictID: Sendable, Hashable {
    public let subject: MergeSubject
    let aspect: MergeAspect
}

/// What of a subject a conflict is about.
enum MergeAspect: Sendable, Hashable { case content, place, deletion }

/// What both versions decided differently: the user can choose the source of truth.
public struct MergeConflict: Sendable, Hashable, Identifiable {
    /// What disagrees.
    public enum Kind: Sendable, Hashable {
        /// The content differs on both sides and neither is known to come from the other. For an entry, the version not
        /// kept goes to its history.
        case edited
        /// Moved to two places.
        case moved
        /// Deleted for good by this side, and edited, moved or not known by the last common version on the other.
        /// Choosing this side deletes it: to the recycle bin when it is on.
        case deletedBy(MergeSide)
        /// Put in the recycle bin by this side, and edited on the other (for a group: something inside was).
        case recycledBy(MergeSide)
        /// Two moves would put groups inside each other: this one is undone unless the user chooses it.
        case nested
    }

    public let id: MergeConflictID
    public let kind: Kind
    /// The side the merge takes without a choice: never a deletion, else the latest, else the open vault.
    public let suggested: MergeSide

    public var subject: MergeSubject { id.subject }
}

/// Why nothing is merged; both versions are unchanged.
public enum DatabaseMergeError: Error, Equatable, Sendable {
    /// The root groups have different UUIDs: another vault, not another version of this one.
    case differentDatabase(mine: UUID, theirs: UUID)
    /// The last common version given is another vault.
    case unrelatedBase
    /// A choice names a conflict the plan does not have.
    case unknownConflict(MergeConflictID)
}

/// What a merge does, worked out before anything changes: the differences and the conflicts, for a screen to show, and
/// the merged vault, once the user has chosen. A value: it holds the versions it compared.
public struct MergePlan: Sendable {
    let engine: MergeEngine
    /// What the merge changes when each conflict takes its suggested side, in document order.
    public let changes: [MergeChange]
    /// What the user can decide, in document order.
    public let conflicts: [MergeConflict]

    /// The side that changed the master key last, when the two versions do not have the same date: the merged vault is to
    /// be saved with that side's key. The engine never sees keys.
    public var keyChange: MergeSide? {
        let mine = MergeTime(engine.mine.database.meta.masterKeyChanged)
        let theirs = MergeTime(engine.theirs.database.meta.masterKeyChanged)
        return mine == theirs ? nil : mine > theirs ? .mine : .theirs
    }

    /// The entry of one version, for a screen to show; nil when that version does not have it.
    public func entry(_ subject: MergeSubject, on side: MergeSide) -> Entry? {
        engine.key(subject).flatMap { engine.tree(side).nodes[$0]?.entry }
    }

    /// The group of one version, without what it holds; nil when that version does not have it.
    public func group(_ subject: MergeSubject, on side: MergeSide) -> Group? {
        engine.key(subject).flatMap { engine.tree(side).nodes[$0]?.group }
    }

    /// The group that holds the object in one version, without what it holds.
    public func parent(of subject: MergeSubject, on side: MergeSide) -> Group? {
        let tree = engine.tree(side)
        return engine.key(subject).flatMap { tree.nodes[$0]?.parent }.flatMap { tree.nodes[$0]?.group }
    }

    /// One version of the vault, for its settings, attachments and icons.
    public func database(_ side: MergeSide) -> Database { engine.tree(side).database }

    /// The merged vault. A conflict without a choice takes its suggested side. `recycleBinName` names the bin when a
    /// chosen deletion needs one and the vault has none. The next merge of the result compares with the version merged here:
    /// its `base` is this plan's `theirs`.
    public func merged(
        choices: [MergeConflictID: MergeSide] = [:], recycleBinName: String, now: KDBXTimestamp
    ) throws(DatabaseMergeError) -> MergeResult {
        let known = Set(conflicts.map(\.id))
        if let unknown = choices.keys.first(where: { !known.contains($0) }) { throw .unknownConflict(unknown) }
        return engine.merged(choices: choices, conflicts: conflicts, recycleBinName: recycleBinName, now: now)
    }
}

/// A merged vault and what was done.
public struct MergeResult: Sendable {
    public let database: Database
    public let summary: MergeSummary
}

/// What a merge did, for a short message.
public struct MergeSummary: Sendable {
    /// What changed, against each of the two versions, in document order.
    public let changes: [MergeChange]
    /// Each conflict of the plan and the side it was settled for. Not the side chosen when that could not be followed: a group
    /// chosen for deletion stays while something in it is kept, and two chosen moves cannot put groups inside each other.
    public let resolved: [MergeConflictID: MergeSide]

    /// How many entries of the open vault the merge changed this way: "3 entries updated from the other copy".
    public func entries(_ kind: MergeChange.Kind, from side: MergeSide = .theirs) -> Int {
        changes.count { change in
            guard change.kind == kind, change.from == side, case .object(.entry, _) = change.subject else { return false }
            return true
        }
    }
}

extension Database {
    /// Compares this vault, as it is open, with `theirs`, another version of it. `base` is the last version both have in
    /// common, as far as the app knows: the vault as it was opened, or as it was last saved, or the `theirs` of the last
    /// merge. It tells which side changed something. Without it, what cannot be told is a conflict.
    public func mergePlan(with theirs: Database, base: Database?) throws(DatabaseMergeError) -> MergePlan {
        guard root.uuid == theirs.root.uuid else {
            throw .differentDatabase(mine: root.uuid, theirs: theirs.root.uuid)
        }
        if let base, base.root.uuid != root.uuid { throw .unrelatedBase }
        let engine = MergeEngine(mine: self, theirs: theirs, base: base)
        let suggested = engine.resolution(choices: [:])
        return MergePlan(engine: engine, changes: suggested.changes, conflicts: engine.conflicts(in: suggested))
    }
}
