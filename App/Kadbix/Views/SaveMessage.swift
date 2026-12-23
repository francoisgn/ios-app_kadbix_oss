// SPDX-License-Identifier: MPL-2.0
import KDBXKit
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// What the user is told when a save does not land: what is known, where the previous version is, and what becomes of
/// the changes (docs/lots/LOT-041-write-protocol.md, part 3).
enum SaveMessage {
    static func title(_ failure: UnlockModel.SaveFailure) -> LocalizedStringResource {
        // The replace was reported done: the changes may be in the file.
        if case .write(.readBack(.unreadable)) = failure.problem { return "Save of “\(failure.vault)” Not Confirmed" }
        switch failure.problem {
        case .interrupted: return "Save of “\(failure.vault)” Not Confirmed"
        case .leftUnsaved: return "Changes to “\(failure.vault)” Not Saved"
        default: return "Could Not Save “\(failure.vault)”"
        }
    }

    /// The reason, and the state of the file.
    static func reason(_ problem: UnlockModel.SaveProblem) -> LocalizedStringResource {
        switch problem {
        case .write(let error): reason(error)
        case .timeUp: "Kadbix was in the background and iOS did not give it enough time to save. Nothing was written."
        case .interrupted:
            """
            Kadbix was closed during the save, so it does not know how it ended. The file should hold your last changes, or the \
            version before them, but Kadbix could not check it.
            """
        case .leftUnsaved:
            "Kadbix was closed while it was in the background, before these changes were saved. The file does not have them."
        case .unknownCause: "The file could not be reached or written. Nothing was written."
        }
    }

    static func reason(_ error: VaultWriteError) -> LocalizedStringResource {
        switch error {
        case .serialization(let error): reason(error)
        case .access(let error), .currentFileUnreadable(let error), .replace(let error): reason(error)
        case .conflict:
            """
            Nothing was overwritten: the file is not the version you opened. Another app or device may have changed it. \
            Kadbix cannot merge the two versions yet.
            """
        case .backup(.noSpace):
            "There is no space left on this device to keep a backup of the previous version. Nothing was written."
        case .backup:
            "The backup of the previous version could not be kept, and Kadbix never saves without one. Nothing was written."
        case .backupNotVerified:
            "The backup of the previous version did not read back correctly. Nothing was written."
        case .readBack(.unreadable):
            """
            The file was replaced, but it could not be read back: Kadbix does not know whether your changes are in it. The \
            previous version is in this vault's backups, inside Kadbix on this device. There is no screen to open them \
            yet: do not delete the app.
            """
        case .readBack(.mismatch(previousIntact: true)):
            "The file did not keep the changes: read back, it holds the previous version."
        case .readBack(.mismatch(previousIntact: false)):
            """
            The file does not hold what Kadbix wrote, and the previous version could not be put back. The previous version \
            is in this vault's backups, inside Kadbix on this device. There is no screen to open them yet: do not delete \
            the app.
            """
        }
    }

    private static func reason(_ error: KDBXSaveError) -> LocalizedStringResource {
        switch error {
        case .kdbx3RequiresUpgrade:
            "This vault is in the older KDBX 3.1 format, which Kadbix reads but does not write. Nothing was written."
        case .noSettings, .versionNotWritable:
            "This vault uses an encryption or a format version that Kadbix reads but does not write. Nothing was written."
        default:
            "The new file did not pass the check that Kadbix makes before it writes. Nothing was written."
        }
    }

    private static func reason(_ error: VaultStorageError) -> LocalizedStringResource {
        switch error {
        case .notFound: "The file is no longer where it was: moved, renamed or deleted. Nothing was written."
        case .noSpace: "There is no space left on this device or in the storage service. Nothing was written."
        case .notPermitted: "The file is read-only, or its storage service does not let Kadbix use it. Nothing was written."
        case .unavailable: "The storage service does not answer: you may be offline. Nothing was written."
        case .failed(let code): "The file could not be reached or written (\(code)). Nothing was written."
        }
    }

    /// What becomes of the changes.
    static func consequence(_ problem: UnlockModel.SaveProblem, lockedMeanwhile: Bool) -> LocalizedStringResource {
        if problem == .interrupted {
            return "Unlock the vault and look for your last changes. If they are missing, make them again."
        }
        if lockedMeanwhile { return "The vault has locked since: the changes are no longer in memory." }
        if case .write(let error) = problem, !error.canBeRetried { return copyByHand }
        return """
        Your changes are still here and you can save again. Kadbix also tries when you leave the app or \
        when the vault locks by itself.
        """
    }

    /// The whole message: when, for a failure said at a later launch; why; what becomes of the changes.
    static func text(_ failure: UnlockModel.SaveFailure) -> String {
        let said = [reason(failure.problem), consequence(failure)]
        let date = failure.date.map { $0.formatted(date: .long, time: .shortened) }
        return ([date].compactMap(\.self) + said.map { String(localized: $0) }).joined(separator: "\n\n")
    }

    static func consequence(_ failure: UnlockModel.SaveFailure) -> LocalizedStringResource {
        // Said at a later launch: the app was closed, and whether the vault had locked before is not known.
        if failure.date != nil, failure.problem != .interrupted {
            return "Kadbix was closed since: the changes are no longer in memory."
        }
        return consequence(failure.problem, lockedMeanwhile: failure.lockedMeanwhile)
    }

    /// Saving again would fail again: what can be done instead (LOT-042 for the merge, #107 for KDBX 3.1).
    static let copyByHand: LocalizedStringResource =
        "Your changes stay here until this vault locks. Before that, copy by hand what you want to keep."

    /// Under "Lock and discard your unsaved changes?".
    static func beforeLock(saveCanWork: Bool) -> LocalizedStringResource {
        saveCanWork
            ? """
            They are not in the file. To keep them, choose Keep Editing, then Save. What Kadbix already saved, \
            also when you left the app, stays in the file.
            """
            : """
            They are not in the file, and saving cannot work now. To keep what matters, choose Keep Editing and \
            copy it by hand. What Kadbix already saved, also when you left the app, stays in the file.
            """
    }
}

extension VaultWriteError {
    /// Whether the same save may work later. False: the next one is known to fail too, so nobody is told to save again.
    var canBeRetried: Bool {
        switch self {
        // The last two: the file may hold bytes that are not the version opened, so the next save is a conflict (#284).
        case .conflict, .serialization, .access(.notFound), .currentFileUnreadable(.notFound), .replace(.notFound),
             .readBack(.unreadable), .readBack(.mismatch(previousIntact: false)):
            false
        default: true
        }
    }
}

#if os(iOS)
/// Whether an alert is really on screen. UIKit refuses one over a screen that already shows something else (an editor's
/// sheet, a question), and SwiftUI does not say so: a failure would be taken for shown.
@MainActor
enum AlertOnScreen {
    static func shows(_ title: String) -> Bool {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        return windows.contains { window in
            var next = window.rootViewController?.presentedViewController
            while let shown = next {
                if let alert = shown as? UIAlertController, alert.title == title { return true }
                next = shown.presentedViewController
            }
            return false
        }
    }
}
#endif

/// The alert of a save that did not land. On the navigation stack: the user may have opened an entry meanwhile.
struct SaveFailureAlert: ViewModifier {
    let model: UnlockModel
    /// The failure on screen. It stays there, and is the one that OK reads, when another one comes meanwhile.
    @State private var presented: UnlockModel.UnreadFailure?
    /// No alert is up, nor on its way out.
    @State private var isFree = true
    static let pause = Duration.seconds(1)
    /// Kept while the alert goes away: its title does not go blank under the user's eyes.
    @State private var shown: UnlockModel.UnreadFailure?

    func body(content: Content) -> some View {
        content
            .onChange(of: model.unread, initial: true) { follow() }
            // The next one, once this alert is gone: SwiftUI drops an alert that is asked for while the last one still goes
            // away, and nothing would say so. No callback tells the end of that animation (under half a second).
            .task(id: presented == nil) {
                guard presented == nil else { return }
                try? await Task.sleep(for: Self.pause)
                if !Task.isCancelled { isFree = true; follow() }
            }
            #if os(iOS)
            // Asked for, and refused: asked again each second, until what is in the way has gone.
            .task(id: presented?.id) {
                guard let failure = presented?.failure else { return }
                try? await Task.sleep(for: Self.pause)
                if !Task.isCancelled, !AlertOnScreen.shows(String(localized: SaveMessage.title(failure))) { presented = nil }
            }
            #endif
            .alert(
                (presented ?? shown).map { Text(SaveMessage.title($0.failure)) } ?? Text(verbatim: ""),
                isPresented: Binding(get: { presented != nil }, set: { if !$0 { presented = nil } }),
                presenting: presented
            ) { unread in
                Button("OK", role: .cancel) { model.saveFailureRead(unread.id) }
            } message: { unread in
                Text(verbatim: SaveMessage.text(unread.failure))
            }
    }

    /// One alert at a time: another failure waits until this one went away.
    private func follow() {
        guard let unread = model.unread, presented == nil || presented?.id == unread.id else { return presented = nil }
        guard isFree || presented != nil else { return }
        isFree = false
        presented = unread
        shown = unread
    }
}
