// SPDX-License-Identifier: MPL-2.0
import Foundation

// Importing another database, or flat records (CSV, text), into this one (#240, epic #239 decisions 3 and 4). Model:
// XSD `TGroup`, `TEntry`, `Meta/CustomIcons`, `Meta/RecycleBinUUID`, `DeletedObjects`
// (https://keepass.info/help/download/KDBX_XML.xsd); pool: kdbx.html "Inner header" field 3 (4.x), `Meta/Binaries`
// (3.1), docs/specs/README.md §3. Import rules the spec does not give: KDBX-NOTES G29.

/// Where imported groups and entries go (epic #239 decision 3).
public enum ImportDestination: Sendable, Equatable {
    /// A new group under the root with this name (a suffix " (2)", " (3)"… when a root group has it), holding the
    /// source's tree. The default the app offers.
    case dedicatedGroup(name: String)
    /// The root, the source's folders kept: a source group goes into the first group of the same name at the same
    /// place (the recycle bin aside), or is added.
    case rootKeepingFolders
    /// The root, every entry directly in it; the source's groups are not imported.
    case rootFlat
    /// An existing group, by the rules of `.rootKeepingFolders`: for a retry into the group an import created.
    case group(UUID)
}

/// What happens to an imported entry whose UUID is already in the vault (epic #239 decision 4).
public enum ImportUUIDPolicy: Sendable, Equatable {
    /// The imported entry, and its history items, get a new UUID; the existing entry is untouched. The default.
    case keepBoth
    /// Merge into the entry of the vault: refused with `DatabaseImportError.mergeUnavailable`. The merge of LOT-016 is of two
    /// versions of one vault (`Database.mergePlan`), not of two vaults.
    case merge
    /// The caller decides per entry (`ImportOptions.resolutions`); an import with an unresolved conflict is refused
    /// with the conflicts.
    case ask
}

/// The caller's answer for one conflict under `ImportUUIDPolicy.ask`.
public enum ImportConflictResolution: Sendable, Equatable {
    /// Import it with a new UUID.
    case keepBoth
    /// Do not import it; the existing entry stays.
    case skip
}

/// A source entry whose UUID a group or an entry of the vault already has.
public struct ImportConflict: Sendable, Equatable, Hashable {
    /// The UUID shared by the source entry and the vault object.
    public let uuid: UUID
    /// True when the vault object is an entry with the same canonical digest, UUID included: importing it would add
    /// an exact copy.
    public let isIdentical: Bool
}

/// Why an import was refused; the vault is unchanged.
public enum DatabaseImportError: Error, Sendable, Equatable {
    /// The source and the vault are the same file (equal identities in `ImportOptions`).
    case sameFile
    /// `ImportUUIDPolicy.merge` is not available yet.
    case mergeUnavailable
    /// `.dedicatedGroup` with a name that is empty or only white space.
    case emptyGroupName
    /// `ImportUUIDPolicy.ask` and these conflicts have no resolution.
    case unresolvedConflicts([ImportConflict])
    /// `.group` names no group of the vault.
    case unknownGroup(UUID)
    /// `ImportOptions.selection` holds these UUIDs (sorted by `uuidString`), which name no group or entry of the source
    /// outside its recycle bin (#159).
    case unknownSelection([UUID])
    /// `ImportOptions.selection` holds these UUIDs (sorted by `uuidString`), each naming more than one group or entry of
    /// the source outside its recycle bin (a malformed file, G4, G27): which one was chosen cannot be told (#261).
    case ambiguousSelection([UUID])
    /// `ImportOptions.selection` is empty: nothing chosen, nothing imported (#159).
    case emptySelection
}

/// How to import.
public struct ImportOptions: Sendable {
    /// Where the imported groups and entries go.
    public var destination: ImportDestination
    /// What happens to an entry whose UUID is already in the vault.
    public var uuidPolicy: ImportUUIDPolicy
    /// Under `.ask`: the answer per conflicting UUID.
    public var resolutions: [UUID: ImportConflictResolution]
    /// An identity of the source file the caller can compare (for example a file resource identifier); with
    /// `targetIdentity`, equal ones refuse the import.
    public var sourceIdentity: String?
    /// The vault file's identity, in the same terms as `sourceIdentity`.
    public var targetIdentity: String?
    /// When set, the user's choice (#159): source entries and groups by UUID, a group with its whole subtree (empty
    /// groups included), each chosen entry with the groups on its way. The UUID policy applies as without a selection
    /// (an entry keeps its UUID unless the vault has it). Nil: the whole source. With `onlySourceEntries` (a retry of
    /// a selected import), only the entries both name are imported. KDBX sources only (`importRecords` ignores it).
    public var selection: Set<UUID>?
    /// When set, only the source entries with these UUIDs are imported, with the groups on their way: a retry of the
    /// entries a verification failed (#185 decision of 2026-12-19), each under a new UUID (import.retry_uuid). For flat
    /// records, pass the records to retry instead.
    public var onlySourceEntries: Set<UUID>?

    /// Options with the defaults of epic #239: keep both, no resolution, no identity.
    public init(
        destination: ImportDestination, uuidPolicy: ImportUUIDPolicy = .keepBoth,
        resolutions: [UUID: ImportConflictResolution] = [:], sourceIdentity: String? = nil, targetIdentity: String? = nil,
        selection: Set<UUID>? = nil, onlySourceEntries: Set<UUID>? = nil
    ) {
        self.selection = selection
        self.onlySourceEntries = onlySourceEntries
        self.destination = destination
        self.uuidPolicy = uuidPolicy
        self.resolutions = resolutions
        self.sourceIdentity = sourceIdentity
        self.targetIdentity = targetIdentity
    }
}

/// One imported entry and what its verification compares.
public struct ImportedEntry: Sendable {
    /// The entry's UUID in the source (for a flat record: the UUID the import gave it).
    public let sourceUUID: UUID
    /// The entry's UUID in the vault.
    public let uuid: UUID
    /// For a flat record: its index in the records passed to `importRecords`.
    public let recordIndex: Int?
    /// The source entry's digest without UUID; for a flat record, nil (`flatDigest` is compared instead).
    let expected: EntryDigest?
    /// For a flat record: the mapped keys and the digest of the record's fields.
    let flat: (keys: Set<String>, digest: [UInt8])?
}

/// What an import did.
public struct ImportResult: Sendable {
    /// The group that received the import: the dedicated group, or the root.
    public let group: UUID
    /// The imported entries, in the order they were imported.
    public let entries: [ImportedEntry]
    /// Source entries not imported because the caller chose `.skip`.
    public let skipped: [UUID]
    /// Entries in the source's recycle bin, not imported (deleted in the source).
    public let recycleBinEntries: [UUID]
    /// Every entry of the whole source (its recycle bin aside) with its content, whatever this run imported, skipped or
    /// left out by `onlySourceEntries`: what `ImportSourceDeletionGate` requires verified.
    let sourceItems: [ImportSourceItem]
}

/// A record of a flat source (CSV row, text block): its fields as mapped by the caller and its folder path.
public struct FlatRecord: Sendable {
    /// Group names from the top down; empty for an entry directly at the destination.
    public var groupPath: [String]
    /// The mapped fields (`Title`, `UserName`, `Password`, `URL`, `Notes` or custom keys), in the record's order.
    public var fields: [EntryField]

    /// A record with these fields in this folder path.
    public init(groupPath: [String] = [], fields: [EntryField]) {
        self.groupPath = groupPath
        self.fields = fields
    }
}
