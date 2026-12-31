// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit

/// What the merge screen lists of a plan (LOT-042, #41): the questions, then what each version has that the other does not. Built once,
/// off the main actor. It holds no hidden value: a protected field, a password or a one-time-password seed is only named.
struct MergeListing: Equatable, Sendable {
    enum ItemKind: Equatable, Sendable { case entry, group, setting(MergeSetting) }

    /// An entry, a group or a setting, as the user knows it.
    struct Item: Equatable, Sendable {
        let kind: ItemKind
        /// Empty for a setting: `MergeMessage` names it.
        var name = ""
    }

    /// What one version did to an item, in one row.
    struct Change: Identifiable, Equatable, Sendable {
        /// The position in its list.
        let id: Int
        let item: Item
        var kinds: [MergeChange.Kind]
        /// The group it is in, in the version the change comes from.
        let place: String?
        /// What an edit changed.
        let differences: [MergeDifference]
    }

    /// A value that differs and may be shown.
    struct Value: Equatable, Sendable {
        let difference: MergeDifference
        let text: String
    }

    /// One version of an item in conflict.
    struct Version: Equatable, Sendable {
        var modified: Date?
        /// The group it is in.
        var place: String?
        var values: [Value] = []
    }

    /// A conflict: the user chooses the version to keep.
    struct Question: Identifiable, Equatable, Sendable {
        let id: MergeConflictID
        let item: Item
        let kind: MergeConflict.Kind
        let suggested: MergeSide
        let mine: Version
        let theirs: Version
        /// What differs and is only named: a hidden value, an attachment, an icon.
        let named: [MergeDifference]

        func version(_ side: MergeSide) -> Version { side == .mine ? mine : theirs }
    }

    let questions: [Question]
    /// What the file brings into the open vault.
    let fromFile: [Change]
    /// What the open vault brings into the file.
    let toFile: [Change]

    init(_ plan: MergePlan) {
        questions = plan.conflicts.map { Self.question($0, in: plan) }
        let asked = Dictionary(grouping: plan.conflicts, by: \.subject).mapValues { $0.map(\.kind) }
        // A change that a question is about is shown there, once.
        let told = plan.changes.filter { change in !(asked[change.subject] ?? []).contains { $0.covers(change.kind) } }
        fromFile = Self.rows(told.filter { $0.from == .theirs }, in: plan)
        toFile = Self.rows(told.filter { $0.from == .mine }, in: plan)
    }

    /// Several changes of one item make one row, where the first of them is.
    private static func rows(_ changes: [MergeChange], in plan: MergePlan) -> [Change] {
        var rows: [Change] = [], positions: [MergeSubject: Int] = [:]
        for change in changes {
            if let position = positions[change.subject] {
                rows[position].kinds.append(change.kind)
                continue
            }
            positions[change.subject] = rows.count
            rows.append(Change(
                id: rows.count, item: item(change.subject, in: plan, first: change.from), kinds: [change.kind],
                place: plan.parent(of: change.subject, on: change.from).map { UnlockModel.shownName($0.name) },
                differences: plan.differences(change.subject)))
        }
        return rows
    }

    private static func item(_ subject: MergeSubject, in plan: MergePlan, first side: MergeSide) -> Item {
        switch subject {
        case .setting(let setting): return Item(kind: .setting(setting))
        case .object(.entry, _):
            let entry = plan.entry(subject, on: side) ?? plan.entry(subject, on: side.other)
            return Item(kind: .entry, name: UnlockModel.shownName(entry?.field("Title")?.value.text))
        case .object(.group, _):
            let group = plan.group(subject, on: side) ?? plan.group(subject, on: side.other)
            return Item(kind: .group, name: UnlockModel.shownName(group?.name))
        }
    }

    private static func question(_ conflict: MergeConflict, in plan: MergePlan) -> Question {
        let differences = conflict.kind == .edited ? plan.differences(conflict.subject) : []
        let hidden = Set(differences.filter { difference in
            MergeSide.allCases.contains { isHidden(difference, of: plan.entry(conflict.subject, on: $0)) }
        })
        let shown = differences.filter { !hidden.contains($0) && $0.isText }
        func version(_ side: MergeSide) -> Version {
            var values = shown.flatMap { difference in
                let all = texts(difference, of: conflict.subject, on: side, in: plan)
                let others = texts(difference, of: conflict.subject, on: side.other, in: plan)
                // Several only when a file repeats a key: those that differ. One side can have fewer.
                let differing = all.indices.filter { index in
                    // By their bytes, as the engine: two spellings of one accent are equal strings.
                    !others.indices.contains(index) || !others[index].utf8.elementsEqual(all[index].utf8)
                }.map { index in
                    let other = others.indices.contains(index) ? others[index] : ""
                    return Value(difference: difference, text: excerpt(of: all[index], against: other))
                }
                return differing.isEmpty ? [Value(difference: difference, text: "")] : differing
            }
            if case .setting(let setting) = conflict.subject, let text = text(setting, in: plan.database(side)) {
                let other = Self.text(setting, in: plan.database(side.other)) ?? ""
                values = [Value(difference: .other, text: excerpt(of: text, against: other))]
            }
            return Version(
                modified: plan.lastChange(of: conflict.subject, on: side)?.date,
                place: plan.parent(of: conflict.subject, on: side).map { UnlockModel.shownName($0.name) }, values: values)
        }
        return Question(
            id: conflict.id, item: item(conflict.subject, in: plan, first: .mine), kind: conflict.kind, suggested: conflict.suggested,
            mine: version(.mine), theirs: version(.theirs), named: differences.filter { !shown.contains($0) })
    }

    /// From just before the first difference: the screen shows a few lines of each version, and two long notes can start alike.
    static func excerpt(of text: String, against other: String) -> String {
        let common = zip(text, other).prefix { $0 == $1 }.count
        let start = text.prefix(common)
        guard common > 80 || start.count(where: \.isNewline) > 2 else { return text }
        var near = start.suffix(40)
        if let line = near.lastIndex(where: \.isNewline) { near = near[near.index(after: line)...] }
        return "…" + near + text.dropFirst(common)
    }

    /// As on the entry's screen (`EntryDetail`): what it masks is not shown here either.
    private static func isHidden(_ difference: MergeDifference, of entry: Entry?) -> Bool {
        guard case .field(let key) = difference else { return false }
        if key == "Password" || EntryDetail.isOTP(key) { return true }
        // All of them: a malformed file can repeat a key.
        return entry?.fields.contains { $0.key == key && ($0.value.isProtected || $0.value.text == nil) } == true
    }

    /// Compared by its bytes, as the engine does.
    private static func texts(_ difference: MergeDifference, of subject: MergeSubject, on side: MergeSide, in plan: MergePlan) -> [String] {
        let entry = plan.entry(subject, on: side), group = plan.group(subject, on: side)
        return switch difference {
        case .name: [group?.name ?? ""]
        case .notes: [group?.notes ?? ""]
        case .field(let key): (entry?.fields ?? []).filter { $0.key.utf8.elementsEqual(key.utf8) }.map { $0.value.text ?? "" }
        case .attachments, .icon, .expiry, .tags, .other: []
        }
    }

    /// The settings that can be told in a few words.
    private static func text(_ setting: MergeSetting, in database: Database) -> String? {
        let meta = database.meta
        func name(_ group: UUID?) -> String? { group.flatMap(database.group).map { UnlockModel.shownName($0.name) } }
        switch setting {
        case .name: return meta.databaseName
        case .description: return meta.databaseDescription
        case .defaultUserName: return meta.defaultUserName
        case .recycleBin:
            guard meta.recycleBinEnabled ?? true else {
                return name(meta.recycleBinUUID).map { String(localized: "Turned off (“\($0)”)") } ?? String(localized: "Turned off")
            }
            return name(meta.recycleBinUUID).map { String(localized: "Turned on, in “\($0)”") } ?? String(localized: "Turned on")
        case .entryTemplates: return name(meta.entryTemplatesGroup) ?? String(localized: "None")
        case .general, .encryption, .customData, .icon: return nil
        }
    }
}

private extension MergeDifference {
    var isText: Bool {
        switch self {
        case .name, .notes, .field: true
        case .attachments, .icon, .expiry, .tags, .other: false
        }
    }
}

private extension MergeConflict.Kind {
    /// Whether the question says this change of the same item already.
    func covers(_ change: MergeChange.Kind) -> Bool {
        switch self {
        case .edited: change == .edited || change == .history
        case .moved, .nested, .recycledBy: change == .moved
        case .deletedBy: true
        }
    }
}
