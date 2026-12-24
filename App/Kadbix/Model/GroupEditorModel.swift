// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit
import Observation

/// The state of the group editor (LOT-040 part 2): name, notes and tags, written through LOT-014
/// `Database.update(_ group:now:)` (docs/lots/LOT-040-edit-screens.md: no group draft for these three fields).
/// Written over the group as it is now, so a change made elsewhere to anything else is kept; a change made elsewhere
/// to these fields reloads the editor instead of being overwritten, as the entry editor does. Text is compared by its
/// UTF-8 bytes, as the entry draft compares it: a change of Unicode normal form is a change (review of #211).
@MainActor
@Observable
final class GroupEditorModel: UnfinishedEdit {
    var name: String
    var notes: String
    /// Comma-separated, as in the entry editor.
    var tagsText: String
    /// Why the last Done did not save; nil once read.
    var notice: EditorNotice?
    /// The group as the editor opened it (or last reloaded it).
    private var stored: Group
    let unlock: UnlockModel
    /// The vault's top group: its name is not the vault's title, and the editor says so (#213).
    let isTopGroup: Bool

    init(group: Group, unlock: UnlockModel) {
        stored = group
        self.unlock = unlock
        isTopGroup = group.uuid == unlock.database?.root.uuid
        name = group.name
        notes = group.notes
        tagsText = EntryEditorModel.tagsText(group.tagList)
        unlock.editing = self
    }

    /// The tags as typed against the stored ones, both as the group would store them (`Group.tagList` drops a repeat,
    /// also one in another Unicode form, and keeps the first), then by bytes as a set, as the entry draft does: order
    /// and repeats are no change, another normal form of a tag is one (review of #211).
    private var tagsChanged: Bool {
        Self.tagSet(TagList.split(tagsText)) != Self.tagSet(stored.tagList)
    }

    private static func tagSet(_ tags: [String]) -> Set<[UInt8]> {
        var probe = Group(name: "")
        probe.tagList = tags
        return Set(probe.tagList.map { Array($0.utf8) })
    }

    var hasChanges: Bool { !Self.same(name, stored.name) || !Self.same(notes, stored.notes) || tagsChanged }

    /// The fields holding a character the file cannot store (#212): shown under each, and Done stays disabled.
    var unwritableFields: [GroupTextField] { edited(stored).unwritableFields }

    /// Done is enabled when something changed and all of it can be written, not while the vault is being saved.
    var canSave: Bool { hasChanges && unwritableFields.isEmpty && !unlock.isSaving }

    /// Cancel asks before throwing changes away.
    var confirmsCancel: Bool { hasChanges }

    /// Done: writes the three fields over the group as it is now. Returns true when the editor closes.
    func save(now: Date = .now) -> Bool {
        guard canSave else { return false }
        guard let current = unlock.group(stored.uuid) else {
            notice = .gone
            return false
        }
        guard Self.same(current.name, stored.name), Self.same(current.notes, stored.notes),
              Self.same(current.tags, stored.tags) else {
            reload(current)
            notice = .changedElsewhere
            return false
        }
        do throws(DatabaseEditError) {
            try unlock.update(edited(current), now: now)
            closed()
            return true
        } catch {
            notice = error == .unknownGroup(stored.uuid) ? .gone : .notSaved
            return false
        }
    }

    /// `group` with the editor's name, notes and tags (tags rewritten only when they changed, so their stored form
    /// stays otherwise).
    private func edited(_ group: Group) -> Group {
        var group = group
        group.name = name
        group.notes = notes
        if tagsChanged { group.tagList = TagList.split(tagsText) }
        return group
    }

    private static func same(_ lhs: String, _ rhs: String) -> Bool {
        lhs.utf8.elementsEqual(rhs.utf8)
    }

    private func reload(_ group: Group) {
        stored = group
        name = group.name
        notes = group.notes
        tagsText = EntryEditorModel.tagsText(group.tagList)
    }
}
