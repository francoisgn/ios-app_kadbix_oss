// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit
import SwiftUI
import Testing
import UIKit
@testable import Kadbix

/// #254, #286: a failure that nobody has read is said, whatever other saves do meanwhile (review round 1 of #287).
@MainActor
@Suite("Unread failures", .timeLimit(.minutes(2)))
struct UnreadFailureTests {
    typealias Setup = AutoLockSaveTests.Setup

    /// "Family" locked by itself and its save failed while the app was away; "Work" is open with an edit.
    static func familyFailedWorkOpen(_ setup: Setup) async throws -> VaultRecord.ID {
        let family = try #require(setup.session.row)
        setup.session.deviceLocked()
        let save = try #require(setup.session.lockSave)
        await setup.held.started()
        setup.session.picked(try setup.sandbox.file("Work.kdbx"))
        await VaultSessionTests.unlockAndWait(setup.session)
        // Edited once away: leaving would start a save of its own (`LeavingSaveTests`).
        setup.session.scenePhaseChanged(.background)
        try SaveStateTests.edit(setup.unlock, "Edited too")
        setup.held.end(.failure(.replace(.noSpace)))
        _ = await save.value
        #expect(setup.unlock.saveFailure?.vault == "Family")
        return family
    }

    enum Next: CaseIterable { case lockLands, lockFails, manualLands, manualFails, manualStops }

    @Test("Another vault's save, by the lock or by the user, whatever its end: the first failure is still said, then the second",
          arguments: Next.allCases)
    func anotherVault(next: Next) async throws {
        let setup = try await Setup()
        let family = try await Self.familyFailedWorkOpen(setup)
        let work = try #require(setup.session.row)
        let save: Task<UnlockModel.SaveOutcome, Never>
        switch next {
        case .lockLands, .lockFails:
            setup.session.deviceLocked()
            save = try #require(setup.session.lockSave)
        default:
            save = Task { await setup.session.save() }
        }
        await setup.held.started(2)
        #expect(setup.unlock.saveFailure?.row == family, "while the second save runs")
        switch next {
        case .lockLands, .manualLands: setup.held.end(.success(SaveStateTests.landed))
        case .lockFails, .manualFails: setup.held.end(.failure(.replace(.notPermitted)))
        case .manualStops: setup.unlock.stopSaving()
        }
        _ = await save.value
        setup.session.scenePhaseChanged(.active)
        #expect(setup.unlock.saveFailure?.row == family)
        let journal = try #require(setup.unlock.journal)
        #expect(journal.ending(of: family) == .noSpace)
        setup.unlock.saveFailureRead(try #require(setup.unlock.unread).id)
        #expect(journal.ending(of: family) == nil)
        if next == .lockFails || next == .manualFails {
            #expect(setup.unlock.saveFailure?.row == work)
            #expect(journal.ending(of: work) == .notPermitted, "not read yet")
        } else {
            #expect(setup.unlock.saveFailure == nil)
        }
    }

    @Test("The same vault opened again and saved: the changes lost before are still said, at the next launch too")
    func sameVaultOpenedAgain() async throws {
        let setup = try await Setup()
        setup.held.end(.failure(.replace(.noSpace)))
        setup.session.deviceLocked()
        _ = await setup.session.lockSave?.value
        await VaultSessionTests.unlockAndWait(setup.session)
        try SaveStateTests.edit(setup.unlock, "Other changes")
        setup.held.end(.success(SaveStateTests.landed))
        await setup.session.save()
        #expect(!setup.unlock.hasUnsavedChanges)
        #expect(setup.unlock.saveFailure?.problem == .write(.replace(.noSpace)))
        #expect(setup.recorded == .noSpace)
        setup.unlock.saveFailureRead(try #require(setup.unlock.unread).id)
        #expect(setup.recorded == nil)
    }

    @Test("The same changes tried again: nothing is said during the try; saved, the failure is no longer true; stopped, it is")
    func sameChangesTriedAgain() async throws {
        for lands in [true, false] {
            let setup = try await Setup()
            setup.held.end(.failure(.replace(.noSpace)))
            await setup.session.save()
            setup.session.deviceLocked()
            await setup.held.started(2)
            #expect(setup.unlock.saveFailure == nil, "the changes are not lost yet")
            if lands { setup.held.end(.success(SaveStateTests.landed)) } else { setup.unlock.stopSaving() }
            _ = await setup.session.lockSave?.value
            #expect(setup.unlock.saveFailure?.problem == (lands ? nil : .write(.replace(.noSpace))))
            #expect(setup.unlock.saveFailure?.lockedMeanwhile == (lands ? nil : true))
            #expect(setup.recorded == (lands ? .saved : .noSpace))
        }
    }

    @Test("Several vaults left by an earlier launch: each one is said, the latest first, without waiting for another return")
    func leftovers() async throws {
        let setup = try await Setup()
        let row = try #require(setup.session.row)
        let other = try setup.session.vaults.recordOpened(setup.sandbox.file("Work.kdbx"))
        let journal = SaveJournal(folder: setup.journalFolder)
        journal.write(.timeUp, for: other, at: Date(timeIntervalSinceReferenceDate: 1))
        journal.write(.underway, for: row, at: Date(timeIntervalSinceReferenceDate: 2))
        let next = SaveLaunchTests.relaunch(setup)
        next.scenePhaseChanged(.active)
        for (vault, problem) in [("Family", UnlockModel.SaveProblem.interrupted), ("Work", .timeUp)] {
            #expect(next.unlock.saveFailure?.vault == vault)
            #expect(next.unlock.saveFailure?.problem == problem)
            next.unlock.saveFailureRead(try #require(next.unlock.unread).id)
        }
        #expect(next.unlock.saveFailure == nil)
        #expect(SaveLaunchTests.relaunch(setup).unlock.saveFailure == nil)
    }

    @Test("At launch, the record of a row that is gone leaves the disk")
    func sweptAtLaunch() async throws {
        let setup = try await Setup()
        let gone = UUID()
        SaveJournal(folder: setup.journalFolder).write(.underway, for: gone)
        let next = SaveLaunchTests.relaunch(setup)
        #expect(next.unlock.saveFailure == nil)
        #expect(SaveJournal(folder: setup.journalFolder).ending(of: gone) == nil)
    }

    // MARK: The alert

    /// The alert on screen, in a window of the test.
    static func alert(in window: UIWindow, titled part: String?) async -> UIAlertController? {
        for _ in 0..<500 {
            var top = window.rootViewController
            while let next = top?.presentedViewController { top = next }
            let alert = top as? UIAlertController
            if part == nil, alert == nil { return nil }
            if let part, let alert, alert.title?.contains(part) == true, !alert.isBeingDismissed, !alert.isBeingPresented { return alert }
            try? await Task.sleep(for: .milliseconds(20))
        }
        Issue.record("the alert did not become \(part ?? "nothing")")
        return nil
    }

    @Test("The alert keeps the failure it shows when another one comes, and shows that one once the first was read")
    func alertKeepsItsFailure() async throws {
        let setup = try await Setup()
        let family = try await Self.familyFailedWorkOpen(setup)
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: Color.clear.modifier(SaveFailureAlert(model: setup.unlock)))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let first = await Self.alert(in: window, titled: "Family")
        setup.held.end(.failure(.replace(.notPermitted)))
        setup.session.deviceLocked()
        _ = await setup.session.lockSave?.value
        try await Task.sleep(for: .milliseconds(500))
        #expect(await Self.alert(in: window, titled: "Family") === first)
        let unread = try #require(setup.unlock.unread)
        #expect(unread.failure.row == family)
        setup.unlock.saveFailureRead(unread.id)
        // The next one waits until the first has gone: asked for earlier, SwiftUI drops it now and then.
        #expect(await Self.alert(in: window, titled: "Work") != nil)
        setup.unlock.saveFailureRead(try #require(setup.unlock.unread).id)
        #expect(await Self.alert(in: window, titled: nil) == nil)
    }

    /// A screen that already shows something else: an editor's sheet.
    struct Busy: View {
        let model: UnlockModel
        @State var showsSheet = true
        let close: AsyncStream<Void>

        var body: some View {
            Color.clear
                .sheet(isPresented: $showsSheet) { Color.clear }
                .modifier(SaveFailureAlert(model: model))
                .task {
                    for await _ in close { showsSheet = false }
                }
        }
    }

    @Test("Something else is on screen when the failure comes, an editor's sheet: said over it, or as soon as it closes")
    func alertAfterASheet() async throws {
        let setup = try await Setup()
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let (close, closing) = AsyncStream<Void>.makeStream()
        window.rootViewController = UIHostingController(rootView: Busy(model: setup.unlock, close: close))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        for _ in 0..<500 where window.rootViewController?.presentedViewController == nil {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(window.rootViewController?.presentedViewController != nil, "the sheet")
        setup.held.end(.failure(.replace(.noSpace)))
        await setup.session.save()
        try await Task.sleep(for: .seconds(2))
        closing.yield()
        #expect(await Self.alert(in: window, titled: setup.unlock.title) != nil)
        setup.unlock.saveFailureShown()
        #expect(await Self.alert(in: window, titled: nil) == nil)
    }

    @Test("OK reads the failure that the alert shows, by its own identifier (source scan)")
    func okReadsWhatIsShown() throws {
        let text = try String(contentsOf: DesignSystemTests.app.appending(path: "Kadbix/Views/SaveMessage.swift"), encoding: .utf8)
        #expect(text.contains("Button(\"OK\", role: .cancel) { model.saveFailureRead(unread.id) }"))
    }
}

extension UnlockModel {
    /// The alert on screen was read.
    func saveFailureShown() {
        if let unread { saveFailureRead(unread.id) }
    }
}
