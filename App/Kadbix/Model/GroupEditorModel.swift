// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit
import Observation

/// The state of the group editor (LOT-040 part 2): name, notes and tags, written through LOT-014
/// `Database.update(_ group:now:)` (docs/lots/LOT-040-edit-screens.md: no group draft for these three fields).
/// Written over the group as it is now, so a change made elsewhere to anything else is kept; a change made elsewhere
/// to these fields reloads the editor instead of being overwritten, as the entry editor does.
@MainActor
@Observable
final class GroupEditorModel {
    var name: String
    var notes: String
    /// Comma-separated, as in the entry editor.
    var tagsText: String
    /// Why the last Done did not save; nil once read.
    var notice: EditorNotice?
    /// The group as the editor opened it (or last reloaded it).
    private var stored: Group
    private let unlock: UnlockModel

    init(group: Group, unlock: UnlockModel) {
        stored = group
        self.unlock = unlock
        name = group.name
        notes = group.notes
        tagsText = EntryEditorModel.tagsText(group.tagList)
    }

    /// Tags compare as a set, as the entry draft does (order and repeats are no change).
    private var tagsChanged: Bool { Set(TagList.split(tagsText)) != Set(stored.tagList) }

    var hasChanges: Bool { name != stored.name || notes != stored.notes || tagsChanged }

    /// Done is enabled when something changed.
    var canSave: Bool { hasChanges }

    /// Cancel asks before throwing changes away.
    var confirmsCancel: Bool { hasChanges }

    /// Done: writes the three fields over the group as it is now. Returns true when the editor closes.
    func save(now: Date = .now) -> Bool {
        guard canSave else { return false }
        guard let current = unlock.group(stored.uuid) else {
            notice = .gone
            return false
        }
        guard current.name == stored.name, current.notes == stored.notes, current.tags == stored.tags else {
            reload(current)
            notice = .changedElsewhere
            return false
        }
        var updated = current
        updated.name = name
        updated.notes = notes
        if tagsChanged { updated.tagList = TagList.split(tagsText) }
        do throws(DatabaseEditError) {
            try unlock.update(updated, now: now)
            return true
        } catch {
            notice = error == .unknownGroup(stored.uuid) ? .gone : .notSaved
            return false
        }
    }

    private func reload(_ group: Group) {
        stored = group
        name = group.name
        notes = group.notes
        tagsText = EntryEditorModel.tagsText(group.tagList)
    }
}
