// SPDX-License-Identifier: MPL-2.0
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import Kadbix

/// #302, #303: the app's own root in a window of the test, from the inactive scene to the last launch window (review of
/// #312, F1).
@MainActor
@Suite("Launch windows on screen", .timeLimit(.minutes(2)), .serialized)
struct LaunchOrderTests {
    @Observable
    final class Stage {
        var phase = ScenePhase.inactive
    }

    /// The root, in the phase that the test sets.
    struct Hosted: View {
        let stage: Stage
        let session: VaultSession
        let launchWindows: LaunchWindows

        var body: some View {
            RootView(session: session, launchWindows: launchWindows).environment(\.scenePhase, stage.phase)
        }
    }

    /// What covers the root: an alert, a sheet, or nothing.
    enum Cover: Equatable { case alert, sheet, nothing }

    /// A first launch, with one vault in the list.
    @MainActor
    final class Launch {
        let sandbox: VaultsModelTests.Sandbox
        let defaults: UserDefaults
        let session: VaultSession
        let record: VaultRecord
        let stage = Stage()
        let window: UIWindow

        /// On a session that is already somewhere.
        convenience init(_ fixture: VaultBackFixture) throws {
            try self.init(fixture.sandbox, fixture.session, fixture.vaultA)
        }

        convenience init(
            leftToSay: Bool = false,
            resolver: @escaping @Sendable (Data) async -> VaultProbe.Resolution = { await VaultProbeTests.patientResolve($0) }
        ) throws {
            let sandbox = try VaultsModelTests.Sandbox()
            let vaults = VaultsModel(
                store: sandbox.store, probe: VaultProbeTests.patientCheck, resolver: resolver, service: VaultsModelTests.patientService)
            let id = try vaults.recordOpened(try sandbox.file("Family.kdbx"))
            let record = try #require(vaults.library.records.first { $0.id == id })
            let folder = sandbox.folder.appending(path: "Saves")
            if leftToSay { SaveJournal(folder: folder).write(.noSpace, for: id) }
            let session = VaultSession(vaults: vaults, unlock: UnlockModel(), journal: SaveJournal(folder: folder))
            try self.init(sandbox, session, record)
        }

        private init(_ sandbox: VaultsModelTests.Sandbox, _ session: VaultSession, _ record: VaultRecord) throws {
            self.sandbox = sandbox
            self.session = session
            self.record = record
            (defaults, window) = try Self.show(session, stage)
        }

        private static func show(_ session: VaultSession, _ stage: Stage) throws -> (UserDefaults, UIWindow) {
            let defaults = try #require(UserDefaults(suiteName: "LaunchOrderTests-\(UUID().uuidString)"))
            let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
            let window = UIWindow(windowScene: scene)
            window.rootViewController = UIHostingController(rootView: Hosted(
                stage: stage, session: session,
                launchWindows: LaunchWindows(version: "1.0", hasNotes: true, usedBefore: false, defaults: defaults)))
            window.makeKeyAndVisible()
            return (defaults, window)
        }

        var cover: Cover {
            guard let shown = window.rootViewController?.presentedViewController else { return .nothing }
            return shown is UIAlertController ? .alert : .sheet
        }

        /// Whether What's New, then Languages, were recorded as shown.
        var recorded: [Bool] {
            let seen = defaults.string(forKey: LaunchWindows.seenVersionKey) != nil
            return [seen, seen && !defaults.bool(forKey: LaunchWindows.languagesDueKey)]
        }

        /// Waits until `cover` covers the root, for up to 10 s.
        func reaches(_ cover: Cover) async -> Bool {
            for _ in 0..<500 {
                if self.cover == cover, window.rootViewController?.presentedViewController?.isBeingDismissed != true { return true }
                try? await Task.sleep(for: .milliseconds(20))
            }
            return false
        }

        /// Whether nothing covers the root for `duration`.
        func staysFree(for duration: Duration) async -> Bool {
            let end = ContinuousClock.now.advanced(by: duration)
            while ContinuousClock.now < end {
                if cover != .nothing { return false }
                try? await Task.sleep(for: .milliseconds(20))
            }
            return true
        }

        func close() { window.rootViewController?.dismiss(animated: false) }
    }

    @Test("What an earlier launch left to say of a save comes first, What's New after its OK, then Languages")
    func order() async throws {
        let launch = try Launch(leftToSay: true)
        defer { launch.window.isHidden = true }
        #expect(await launch.staysFree(for: .milliseconds(500)), "the scene is not active yet")
        #expect(launch.recorded == [false, false])
        launch.stage.phase = .active
        #expect(await launch.reaches(.alert))
        try await Task.sleep(for: .seconds(1))
        #expect(launch.cover == .alert)
        #expect(launch.recorded == [false, false], "nothing asked for behind the message")
        launch.session.unlock.saveFailureRead(try #require(launch.session.unlock.unread).id)
        #expect(await launch.reaches(.sheet))
        #expect(launch.recorded == [true, false], "What's New")
        launch.close()
        for _ in 0..<250 where launch.recorded != [true, true] { try await Task.sleep(for: .milliseconds(20)) }
        #expect(await launch.reaches(.sheet))
        #expect(launch.recorded == [true, true], "Languages")
    }

    @Test("A vault that is slow to open is never covered: What's New waits until My Vaults is back")
    func slowVault() async throws {
        let (gate, open) = AsyncStream<Void>.makeStream()
        let launch = try Launch(resolver: { bookmark in
            for await _ in gate { break }
            return await VaultProbeTests.patientResolve(bookmark)
        })
        defer { launch.window.isHidden = true }
        let opening = Task { await launch.session.open(launch.record) }
        await Task.yield()
        launch.stage.phase = .active
        #expect(await launch.staysFree(for: .seconds(2)), "over a vault that opens")
        open.yield()
        await opening.value
        #expect(launch.session.path == [.vault])
        #expect(await launch.staysFree(for: .seconds(2)), "over the unlock screen")
        #expect(launch.recorded == [false, false], "nothing lost")
        launch.session.path = []
        #expect(await launch.reaches(.sheet))
        #expect(launch.recorded == [true, false])
    }

    @Test("A vault left unlocked behind My Vaults holds them (#253): its row's Lock stays in reach. They come once it is locked")
    func unlockedBehindMyVaults() async throws {
        let fixture = try await VaultBackFixture()
        fixture.session.path = []
        #expect(fixture.isOpened)
        let launch = try Launch(fixture)
        defer { launch.window.isHidden = true }
        launch.stage.phase = .active
        #expect(await launch.staysFree(for: .seconds(2)), "over the row of an unlocked vault")
        #expect(launch.recorded == [false, false], "nothing lost")
        launch.session.requestLock()
        #expect(await launch.reaches(.sheet))
        #expect(launch.recorded == [true, false])
    }

    @Test("Back refused for unsaved changes builds the stack again (#253): Languages still comes in the same launch")
    func stackBuiltAgain() async throws {
        let fixture = try await VaultBackFixture()
        VaultSessionTests.lockAndLeave(fixture.session)
        let launch = try Launch(fixture)
        defer { launch.window.isHidden = true }
        launch.stage.phase = .active
        #expect(await launch.reaches(.sheet))
        #expect(launch.recorded == [true, false], "What's New")
        // Something holds Languages when What's New closes: here, a vault on screen.
        await launch.session.open(launch.record)
        await VaultSessionTests.unlockAndWait(launch.session)
        launch.close()
        #expect(await launch.reaches(.nothing))
        try fixture.edit()
        let stack = launch.session.stackID
        launch.session.path = []
        #expect(launch.session.stackID != stack, "refused")
        #expect(await launch.reaches(.alert))
        launch.session.leaveRefused = false
        #expect(await launch.reaches(.nothing))
        #expect(launch.recorded == [true, false])
        launch.session.discardAndLock()
        launch.session.path = []
        #expect(await launch.reaches(.sheet))
        #expect(launch.recorded == [true, true], "Languages")
    }

    @Test("The file picker holds the launch windows too, and so does a vault on screen")
    func picking() throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let session = VaultSession(vaults: VaultsModelTests.patient(sandbox.store), unlock: UnlockModel())
        #expect(!session.holdsLaunchWindows)
        session.openNew()
        #expect(session.holdsLaunchWindows)
        session.isImporting = false
        #expect(!session.holdsLaunchWindows)
        session.path = [.vault]
        #expect(session.holdsLaunchWindows, "a vault on screen")
    }

    @Test("What is asked or said of a vault (#299) never meets a launch window: held with the vault, dropped when it is left")
    func deletionQuestion() async throws {
        let session = try await VaultBackFixture().session
        let root = try #require(session.unlock.database?.root.uuid)
        session.places.startDelete(.object(.group(root)))
        #expect(session.places.notice != nil, "refused, and said")
        #expect(session.holdsLaunchWindows)
        session.path = []
        #expect(session.places.notice == nil && session.places.question == nil)
        #expect(session.holdsLaunchWindows, "still unlocked")
        session.requestLock()
        #expect(!session.holdsLaunchWindows, "locked")
    }
}
