// SPDX-License-Identifier: MPL-2.0
import Foundation

/// A text field of a group that an editor changes (XSD `TGroup`: `Name`, `Notes`, `Tags`).
public enum GroupTextField: Sendable, Equatable, CaseIterable {
    /// `Name`.
    case name
    /// `Notes`.
    case notes
    /// `Tags`.
    case tags
}

extension Group {
    /// The fields of this group holding a character XML 1.0 cannot carry (§2.2 `Char`: a control character other
    /// than tab, LF and CR, U+FFFE, U+FFFF), in field order: a save would refuse them
    /// (`DatabaseXMLWriteError.invalidCharacter`). An editor checks it before `Database.update(_ group:now:)`, as
    /// `EntryDraft.validate()` does for entries (#212).
    public var unwritableFields: [GroupTextField] {
        GroupTextField.allCases.filter { field in
            switch field {
            case .name: !DatabaseXMLWriter.canWrite(name)
            case .notes: !DatabaseXMLWriter.canWrite(notes)
            case .tags: !DatabaseXMLWriter.canWrite(tags)
            }
        }
    }
}
