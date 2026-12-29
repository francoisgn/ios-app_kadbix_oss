// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit
import SwiftUI
import Testing
import UIKit
@testable import Kadbix

/// `ui.vault_back` (#253) with the saves of LOT-041: back waits for the save, says what is true at that moment, and drops
/// nothing that is still to be said. The write is played (`SaveStateTests.HeldSave`).
@MainActor
@Suite("Back and the saves (ui.vault_back)", .timeLimit(.minutes(2)), .serialized)
struct VaultBackSavingTests {
    typealias Setup = AutoLockSaveTests.Setup
    typealias Screens = VaultBackScreenTests

    /// Back was refused: the vault is on screen with its edits, and the alert says `reason`.
    static func expectRefused(_ setup: Setup, _ reason: VaultSession.LeaveRefusal, _ route: Comment) {
        #expect(setup.session.path == [.vault], route)
        #expect(setup.session.isOpened && setup.unlock.hasUnsavedChanges, route)
        #expect(setup.session.leaveRefused, route)
        #expect(setup.session.leaveRefusal == reason, route)
        setup.session.leaveRefused = false
    }

    @Test("Back waits for a save under way, and says so; Lock from another route does not ask what is not true then")
    func duringASave() async throws {
        let setup = try await Setup()
        let session = setup.session
        session.path = []
        Self.expectRefused(setup, .unsaved, "before the save")
        let save = Task { await session.save() }
        await setup.held.started()
        session.path = []
        Self.expectRefused(setup, .saving, "popped during the save")
        session.refuseLeaving()
        Self.expectRefused(setup, .saving, "the greyed button during the save")
        session.requestLock()
        #expect(!session.confirmingLock, "\"Discard\" would not be true: the save goes on")
        Self.expectRefused(setup, .saving, "Lock during the save")
        setup.held.end(.success(SaveStateTests.landed))
        #expect(await save.value == .saved(setup.url))
        // Saved: back works, the vault stays unlocked on its row, and its lock has nothing more to save.
        #expect(!session.blocksLeaving)
        session.path = []
        #expect(session.path.isEmpty && session.unlockedRow == session.row && !session.leaveRefused)
        session.deviceLocked()
        #expect(setup.unlock.phase == .locked && session.lockSave == nil && setup.unlock.lateSave == nil)
        #expect(setup.unlock.saveFailure == nil)
    }

    @Test("After a failed save back stays blocked, and does not advise a save that cannot work",
          arguments: [(VaultWriteError.replace(.noSpace), VaultSession.LeaveRefusal.unsaved),
                      (.conflict(found: SaveMessageTests.fingerprint), .cannotSave), (.access(.notFound), .cannotSave)])
    func afterAFailure(error: VaultWriteError, reason: VaultSession.LeaveRefusal) async throws {
        let setup = try await Setup()
        setup.held.end(.failure(error))
        #expect(await setup.session.save() == .failed(error))
        setup.session.path = []
        Self.expectRefused(setup, reason, "popped before the failure was read")
        #expect(setup.unlock.saveFailure?.problem == .write(error), "still to be read")
        setup.unlock.saveFailureShown()
        setup.session.refuseLeaving()
        Self.expectRefused(setup, reason, "after it was read")
    }

    @Test("Back after a refusal for the size: saving cannot work; an edit can help, so Save is advised again (#319)")
    func afterARefusalForTheSize() async throws {
        let setup = try await AutoLockSaveTests.Setup()
        setup.held.end(.failure(.replace(.tooLarge)))
        await setup.session.save()
        setup.session.refuseLeaving()
        #expect(setup.session.leaveRefusal == .cannotSave)
        try SaveStateTests.edit(setup.unlock, "Smaller")
        setup.session.refuseLeaving()
        #expect(setup.session.leaveRefusal == .unsaved)
    }

    @Test("A KDBX 3.1 vault, never written in place: back says that saving cannot work")
    func kdbx31() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let url = sandbox.folder.appending(path: "Old.kdbx")
        try DatabaseOpenerTests.fixture("keepassxc-2.7.6/password.kdbx").write(to: url)
        let session = VaultSession(vaults: VaultsModelTests.patient(sandbox.store), unlock: UnlockModel())
        session.picked(url)
        session.unlock.password = try DatabaseOpenerTests.password()
        await VaultSessionTests.unlockAndWait(session)
        try SaveStateTests.edit(session.unlock, "Edited")
        session.refuseLeaving()
        #expect(session.leaveRefusal == .cannotSave)
    }

    @Test("What the alert says: not saved, saving first; how to save, or that it cannot work; Lock never during a save")
    func texts() {
        let said = [VaultSession.LeaveRefusal.unsaved, .saving, .cannotSave].map { String(localized: SaveMessage.leaveRefused($0)) }
        #expect(Set(said).count == 3)
        let (save, lock) = (String(localized: "Save"), String(localized: "Lock"))
        #expect(said[0].contains(save) && said[0].contains(lock))
        #expect(!said[1].contains(lock), "it is off then")
        #expect(said[2].contains(lock))
    }

    @Test("Left with everything saved: a group picker does not follow to My Vaults")
    func pickerStaysBehind() async throws {
        let fixture = try await PlacesModelTests.fixture()
        fixture.places.startMove(.entry(fixture.top))
        try #require(fixture.places.picker != nil)
        fixture.session.path = []
        #expect(fixture.session.isOpened)
        #expect(fixture.places.picker == nil)
    }

    @Test("Another vault opens: the first one locks as Lock does, and nothing it had to say is left in the same turn",
          arguments: [true, false])
    func anotherVault(fromRow: Bool) async throws {
        let fixture = try await PlacesModelTests.fixture()
        let session = fixture.session
        let other = try fixture.sandbox.file("B.kdbx")
        try session.vaults.recordOpened(other)
        fixture.places.say(.restored(name: "Known", group: "B", fallback: nil))
        session.path = []
        #expect(fixture.places.notice == nil, "left with the vault's screen (#300)")
        fixture.places.say(.restored(name: "Known", group: "B", fallback: nil))
        #expect(fixture.places.notice == nil, "nothing of the vault is said on My Vaults")
        if fromRow {
            await session.open(try #require(session.vaults.record(of: other)))
        } else {
            session.openNew()
            session.picked(other)
        }
        #expect(fixture.places.notice == nil, "names of the first vault")
        #expect(session.unlock.fileURL == other && session.unlock.phase == .locked)
        #expect(session.row == session.vaults.record(of: other)?.id)
    }

    // MARK: On screen, on the app's own stack

    /// Pops to My Vaults as UIKit does, and waits until the vault is back on screen in a new stack.
    static func refusePop(_ session: VaultSession, _ screen: Screens.Screen) async throws {
        let stack = session.stackID
        screen.navigation?.popToRootViewController(animated: false)
        #expect(try await Screens.reaches { session.stackID == stack + 1 && screen.showsVault(hidingBack: true) }, "a new stack")
    }

    @Test("A failure waits to be said while back is refused: the new stack drops neither alert, and back still answers after")
    func newStackKeepsFailure() async throws {
        let setup = try await Setup()
        let session = setup.session
        let screen = try Screens.Screen(session)
        defer { screen.close() }
        #expect(try await Screens.reaches { screen.showsVault(hidingBack: true) }, "unsaved")
        // In one turn: both are asked for while the old stack is still in its pop.
        screen.navigation?.popToRootViewController(animated: true)
        setup.unlock.tell(.init(row: UUID(), date: nil, ending: .timeUp), of: "Family")
        // Whichever comes first.
        var seen: [String] = []
        for _ in 1...2 {
            let alert = try #require(await SaveFailureAlertTests.alert(in: screen.window, titled: ""))
            seen.append(try #require(alert.title))
            try await read(alert, setup, screen)
        }
        #expect(seen.contains(String(localized: "Changes Not Saved")) && seen.contains { $0.contains("Family") }, "\(seen)")
        #expect(setup.unlock.unread == nil && screen.showsVault(hidingBack: true) && session.path == [.vault])
        session.refuseLeaving()
        #expect(await SaveFailureAlertTests.alert(in: screen.window, titled: String(localized: "Changes Not Saved")) != nil)
    }

    /// OK, as a finger does it: UIKit takes the alert down, and its button's action runs.
    private func read(_ alert: UIAlertController, _ setup: Setup, _ screen: Screens.Screen) async throws {
        alert.dismiss(animated: true)
        if alert.title == String(localized: "Changes Not Saved") {
            setup.session.leaveRefused = false
        } else {
            setup.unlock.saveFailureShown()
        }
        #expect(try await Screens.reaches { screen.host.presentedViewController !== alert }, "read")
    }

    @Test("What a restore did is to be said while back is refused: the new stack says it")
    func newStackKeepsRestore() async throws {
        let fixture = try await PlacesModelTests.fixture()
        let screen = try Screens.Screen(fixture.session)
        defer { screen.close() }
        #expect(try await Screens.reaches { screen.showsVault(hidingBack: false) }, "saved")
        fixture.places.restore(.entry(fixture.known))
        fixture.session.path = []
        var titles: Set<String> = []
        #expect(try await Screens.reaches {
            guard let alert = screen.host.presentedViewController as? UIAlertController, !alert.isBeingDismissed else {
                return titles.count == 2
            }
            titles.insert(alert.title ?? "")
            if alert.title == String(localized: "Changes Not Saved"), !alert.isBeingPresented {
                alert.dismiss(animated: true)
                fixture.session.leaveRefused = false
            } else if !alert.isBeingPresented, titles.count == 1, fixture.session.leaveRefused {
                alert.dismiss(animated: true)
                fixture.places.noticeRead()
            }
            return titles.count == 2
        }, "\(titles)")
        #expect(titles.contains(String(localized: "Restored")), "\(titles)")
    }

    /// The group picker itself is on screen, by its title: the alert of the refused pop is presented too.
    static func showsPicker(_ screen: Screens.Screen) -> Bool {
        var next = screen.host.presentedViewController
        while let shown = next {
            let title = Screens.navigation(shown)?.navigationBar.topItem?.title
            if title == String(localized: "Choose a Group"), !shown.isBeingDismissed { return true }
            next = shown.presentedViewController
        }
        return false
    }

    @Test("The group picker is up while a pop is refused: the same picker stays, and still moves")
    func newStackKeepsPicker() async throws {
        let fixture = try await PlacesModelTests.fixture()
        let screen = try Screens.Screen(fixture.session)
        defer { screen.close() }
        #expect(try await Screens.reaches { screen.showsVault(hidingBack: false) }, "saved")
        try SaveStateTests.edit(fixture.unlock, "Edited")
        fixture.places.startMove(.entry(fixture.top))
        let picker = try #require(fixture.places.picker)
        #expect(try await Screens.reaches { Self.showsPicker(screen) }, "the picker")
        try await Self.refusePop(fixture.session, screen)
        try await Task.sleep(for: .seconds(1))
        #expect(fixture.places.picker === picker)
        let isShown = try await Screens.reaches { Self.showsPicker(screen) }
        // Intermittent: the sheet and the alert of the refused pop are asked for together, and iOS 26 may keep only the alert.
        withKnownIssue("iOS 26: the picker is not always shown again (#329)", isIntermittent: true) {
            #expect(isShown, "on screen, not only in the model")
        } when: {
            if #available(iOS 27, *) { false } else { true }
        }
        #expect(picker.choose(try PlacesModelTests.row(fixture.groupB, picker)))
        #expect(fixture.parent(.entry(fixture.top)) == fixture.groupB)
    }

    @Test("Back or Lock asked for while another alert still goes away: said all the same",
          arguments: [true, false])
    func askedDuringAnotherAlert(back: Bool) async throws {
        let setup = try await Setup()
        let session = setup.session
        let screen = try Screens.Screen(session)
        defer { screen.close() }
        #expect(try await Screens.reaches { screen.showsVault(hidingBack: true) }, "unsaved")
        setup.held.end(.failure(.replace(.noSpace)))
        await session.save()
        #expect(await SaveFailureAlertTests.alert(in: screen.window, titled: setup.unlock.title) != nil)
        setup.unlock.saveFailureShown()
        // In the same turn as OK.
        let title = String(localized: back ? "Changes Not Saved" : "Lock and discard your unsaved changes?")
        if back { session.refuseLeaving() } else { session.requestLock() }
        #expect(await SaveFailureAlertTests.alert(in: screen.window, titled: title) != nil)
    }
}
