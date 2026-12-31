// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit

/// A merge ready to be saved (LOT-042, #41): what the file will hold, and what the open vault becomes once it does. Until then the
/// open vault is not touched.
struct MergedVault: Sendable {
    let database: Database
    /// What saves it: the key, the limits, and the file as it was read for this merge. That version is the `base` of the next merge
    /// (docs/lots/LOT-016-merge-engine.md, step 4).
    let context: VaultSaveContext
    let report: MergeReport
    /// Set when `context` has a key typed on the merge screen: what this device remembers of the old one goes once it is saved.
    let newKey: NewKey?

    struct NewKey: Sendable {
        let keyFile: URL?
    }

    /// Applies `plan`. `earlier`: what a merge of the same edits brought already, when the file changed again before its save.
    init(
        _ plan: MergePlan, choices: [MergeConflictID: MergeSide] = [:], context: VaultSaveContext, newKey: NewKey? = nil,
        earlier: MergeReport? = nil, isAutomatic: Bool = false, now: Date = .now
    ) throws(DatabaseMergeError) {
        let result = try plan.merged(
            choices: choices, recycleBinName: String(localized: "Recycle Bin"), now: KDBXTimestamp(now))
        database = result.database
        var context = context
        context.base = plan.database(.theirs)
        self.context = context
        self.newKey = newKey
        report = MergeReport(result.summary, earlier: earlier, isAutomatic: isAutomatic)
    }
}

/// What a merge brought into the open vault, in numbers: no name, so that it can outlive a lock.
struct MergeReport: Equatable, Sendable {
    /// Tells it from another merge with the same numbers.
    let id = UUID()
    var added = 0, updated = 0, moved = 0, deleted = 0
    /// Groups, settings, and entries whose history alone grew.
    var others = 0
    /// Conflicts that the user settled.
    var settled = 0
    var isAutomatic = false
    /// The vault it is about, once saved.
    var row: VaultRecord.ID?

    init(_ summary: MergeSummary, earlier: MergeReport? = nil, isAutomatic: Bool = false) {
        self.isAutomatic = isAutomatic
        added = summary.entries(.added) + (earlier?.added ?? 0)
        updated = summary.entries(.edited) + (earlier?.updated ?? 0)
        moved = summary.entries(.moved) + (earlier?.moved ?? 0)
        deleted = summary.entries(.deleted) + (earlier?.deleted ?? 0)
        let named = [MergeChange.Kind.added, .edited, .moved, .deleted].reduce(0) { $0 + summary.entries($1) }
        others = summary.changes.count { $0.from == .theirs } - named + (earlier?.others ?? 0)
        settled = summary.resolved.count + (earlier?.settled ?? 0)
    }

    /// The other version had nothing that this vault did not have.
    var isEmpty: Bool { added + updated + moved + deleted + others + settled == 0 }
}

/// "Always merge automatically" (#41): a save that finds another version of the file merges it and saves the result, when there is
/// nothing to ask. With a question, or anything it cannot do, it ends as the conflict it met.
struct AutomaticMerge: Sendable {
    /// The common version of the open vault and its file.
    let base: Database
    let reread: UnlockModel.Reread
    let write: UnlockModel.Saver

    struct Written: Sendable {
        let result: Result<VaultFingerprint, VaultWriteError>
        /// What the file holds, when it is a merge.
        var merged: MergedVault?
    }

    /// How often a file that changes again before the save is merged again, so that this ends.
    static let attempts = 3

    /// After `conflict`, the end of the save `request`.
    func run(after conflict: VaultWriteError, of request: VaultSaveRequest, _ control: SaveControl) async -> Written {
        var (request, base, error) = (request, base as Database?, conflict)
        var report: MergeReport?
        for _ in 0..<Self.attempts {
            guard case .conflict = error, !control.isStopped,
                  case .success(let theirs) = await reread(request.url, request.context),
                  let plan = try? request.database.mergePlan(with: theirs.database, base: base), plan.conflicts.isEmpty,
                  let merged = try? MergedVault(plan, context: theirs.saving, earlier: report, isAutomatic: true) else { break }
            request.database = merged.database
            request.context = merged.context
            switch await write(request, control) {
            case .success(let written): return Written(result: .success(written), merged: merged)
            case .failure(let failure): (base, report, error) = (merged.context.base, merged.report, failure)
            }
        }
        return Written(result: .failure(error))
    }
}
