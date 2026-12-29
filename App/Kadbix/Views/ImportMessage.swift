// SPDX-License-Identifier: MPL-2.0
import KDBXKit
import SwiftUI

/// What the user is told of an import (#252).
enum ImportMessage {
    /// The toolbar button, read by VoiceOver: its name, and why it is off.
    static func button(_ unavailable: ImportModel.Unavailable?) -> LocalizedStringResource {
        switch unavailable {
        case nil: "Import"
        case .saving: "Import, unavailable: the vault is being saved"
        case .cannotSave: "Import, unavailable: this vault cannot be saved"
        case .notEditable: "Import, unavailable: this vault cannot be edited"
        }
    }

    static func problem(_ problem: ImportFlow.SourceProblem) -> LocalizedStringResource {
        switch problem {
        case .openVault: "This is the vault you have open, or an exact copy of it. Choose another file."
        case .open(let error): error.message
        case .closedOnLeaving: "Kadbix closed this file when you left the app. Unlock it again to go on."
        }
    }

    static func place(_ place: ImportFlow.Place) -> LocalizedStringResource {
        switch place {
        case .newGroup: "In a new group"
        case .topKeepingGroups: "In the top group, with the file’s groups"
        case .topFlat: "In the top group, without the file’s groups"
        }
    }

    /// What the choice does.
    static func explanation(_ place: ImportFlow.Place) -> LocalizedStringResource {
        switch place {
        case .newGroup: "The file’s groups are kept inside the new group."
        case .topKeepingGroups: "The entries of a group go into the group of the same name when this vault has one."
        case .topFlat: "Every entry goes straight into the top group."
        }
    }

    static func stage(_ stage: ImportFlow.Stage) -> LocalizedStringResource {
        switch stage {
        case .importing: "Importing…"
        case .saving: "Saving…"
        case .checking: "Checking every entry…"
        }
    }

    static func title(_ ending: ImportFlow.Ending) -> LocalizedStringResource {
        switch ending {
        case .imported: "Import Complete"
        case .differing: "Import Incomplete"
        case .unchecked: "Imported, Not Checked"
        case .notImported: "Nothing Was Imported"
        }
    }

    /// Under the title: what is known, then what can be done.
    static func text(_ ending: ImportFlow.Ending, canRetry: Bool) -> [LocalizedStringResource] {
        switch ending {
        case .imported:
            ["Every entry was read again in the saved vault and is the same as in the file. The file was not changed."]
        case .unchecked:
            [
                "The entries are saved in this vault, but Kadbix could not read it again to compare them with the file.",
                "The file was not changed. Keep it until the check has passed, or until you have looked at the entries yourself."
            ]
        case .differing(let report):
            differing(report, canRetry: canRetry)
        case .notImported(let failure):
            [reason(failure), "This vault is as it was before the import, and the file you chose was not changed."]
                + [advice(failure)].compactMap(\.self)
        }
    }

    private static func differing(_ report: ImportReport, canRetry: Bool) -> [LocalizedStringResource] {
        var said: [LocalizedStringResource] = [
            "Read again in the saved vault, the entries below were not the same as in the file. Their copies were removed from this vault."
        ]
        if report.removalUnsaved {
            said.append("Removing them is not saved yet. Close this window, then tap Save.")
        }
        if let failure = report.retryFailure { said.append(reason(failure)) }
        said.append(canRetry
            ? "The file still has them: you can try them again."
            : "The file still has them: keep it. You can import it again, or copy by hand what you need.")
        return said
    }

    static func reason(_ failure: ImportFlow.Failure) -> LocalizedStringResource {
        switch failure {
        case .save(let problem): SaveMessage.reason(problem)
        case .stopped: "You stopped the save before the vault’s file was replaced."
        case .refused: "The open vault changed, or could not take these entries."
        }
    }

    /// What to do next, when it is not only to try again.
    private static func advice(_ failure: ImportFlow.Failure) -> LocalizedStringResource? {
        switch failure {
        case .save(.write(.conflict)):
            "To import, lock this vault and unlock it again: Kadbix then reads the latest version of its file."
        case .save(.write(.access(.notFound))), .save(.write(.currentFileUnreadable(.notFound))), .save(.write(.replace(.notFound))):
            "To import, lock this vault, then find its file again from My Vaults."
        default: nil
        }
    }
}
