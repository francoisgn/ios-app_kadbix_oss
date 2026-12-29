// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit
import Testing
@testable import Kadbix

/// #252: Retry when the file has no copy at all, after the app was left, and a second tap: nothing comes twice, and the
/// screen says what the vault holds.
@MainActor
@Suite("Import: retry", .timeLimit(.minutes(2)))
struct ImportRetryTests {
    typealias Setup = ImportSaveTests.Setup

    nonisolated static func drop(_ title: String, in vault: inout Database) {
        func walk(_ group: inout Group) {
            group.entries.removeAll { $0.field("Title")?.value.text == title }
            for index in group.groups.indices { walk(&group.groups[index]) }
        }
        walk(&vault.root)
    }

    /// An import whose entry "Three" differed in the file: it is on its last screen, with Retry.
    static func differing(_ setup: Setup) async throws -> ImportFlow {
        setup.readsBack { count, vault in if count == 1 { ImportSaveTests.tamper("Three", in: &vault) } }
        let flow = try await setup.preview()
        try await ImportSaveTests.run(setup, saves: 2) { flow.start() }
        try #require(flow.canRetry && setup.titles().filter { $0 == "Three" }.isEmpty)
        return flow
    }

    static func leave(_ setup: Setup) {
        setup.session.scenePhaseChanged(.background)
        setup.session.scenePhaseChanged(.active)
    }

    static func count(_ title: String, _ setup: Setup) -> [Int] {
        [setup.titles(), ImportFixture.allTitles(setup.held.requests.last?.database)].map { $0.filter { $0 == title }.count }
    }

    @Test("The file does not have an entry at all: it leaves the open vault too, and Retry brings it once")
    func missing() async throws {
        let setup = try await Setup()
        setup.readsBack { count, vault in if count == 1 { Self.drop("Three", in: &vault) } }
        let flow = try await setup.preview()
        flow.groupName = "Here"
        try await ImportSaveTests.run(setup, saves: 2) { flow.start() }
        #expect(flow.step == .ended(.differing(ImportReport(imported: 2, group: "Here", missing: ["Three"]))))
        #expect(Self.count("Three", setup) == [0, 0] && !setup.unlock.hasUnsavedChanges)
        try await ImportSaveTests.run(setup, saves: 1) { flow.retry() }
        #expect(flow.step == .ended(.imported(ImportReport(imported: 3, group: "Here"))))
        #expect(Self.count("Three", setup) == [1, 1])
    }

    @Test("The app was left on that screen: Retry is still there, asks for the file's password, then brings only what is missing",
          arguments: [false, true])
    func leftBeforeRetry(choosesAgain: Bool) async throws {
        let setup = try await Setup()
        let flow = try await Self.differing(setup)
        let screen = flow.step
        Self.leave(setup)
        #expect(flow.source == nil && flow.step == screen && flow.canRetry)
        flow.retry()
        #expect(flow.step == .source && flow.problem == .closedOnLeaving)
        #expect(setup.held.requests.count == 2)
        // The same content, picked again.
        if choosesAgain { flow.choose(try setup.sandbox.file("Copy.kdbx")) }
        flow.password = "typed"
        try await ImportSaveTests.run(setup, saves: 1) { flow.open() }
        guard case .ended(.imported(let report)) = flow.step else {
            Issue.record("\(flow.step)")
            return
        }
        #expect(report.imported == 3 && report.missing.isEmpty)
        for title in ["One", "Two", "Three"] { #expect(Self.count(title, setup) == [1, 1]) }
    }

    @Test("The app was left while a retry began: unlocked again, the file brings only what is missing, and that retry still counts as one")
    func leftDuringRetry() async throws {
        let setup = try await Setup()
        let flow = try await Self.differing(setup)
        flow.retry()
        Self.leave(setup)
        await flow.task?.value
        #expect(flow.step == .source && flow.problem == .closedOnLeaving)
        #expect(flow.retriesLeft == 2 && setup.held.requests.count == 2)
        try await ImportSaveTests.run(setup, saves: 1) { flow.open() }
        #expect(flow.retriesLeft == 1)
        for title in ["One", "Two", "Three"] { #expect(Self.count(title, setup) == [1, 1]) }
    }

    @Test("Another file, or the same one changed meanwhile, is a new import: previewed, not retried", arguments: [true, false])
    func otherFile(isChosen: Bool) async throws {
        final class Bytes: @unchecked Sendable { var text = "source" }
        let setup = try await Setup()
        let (bytes, source) = (Bytes(), setup.source)
        let key = try CompositeKey(password: "", keyFile: nil)
        setup.imports.openSource = { file, _ in
            let text = file.lastPathComponent == "Other.kdbx" ? "other" : bytes.text
            return .success(OpenedVault(database: source, saving: VaultSaveContext(
                key: key, openOptions: DatabaseOpener.options(),
                fingerprint: VaultFingerprint(contents: Data(text.utf8), modificationDate: nil))))
        }
        let flow = try await Self.differing(setup)
        Self.leave(setup)
        flow.retry()
        if isChosen { flow.choose(try setup.sandbox.file("Other.kdbx")) } else { bytes.text = "changed" }
        flow.open()
        await flow.task?.value
        guard case .preview(let preview) = flow.step else {
            Issue.record("\(flow.step)")
            return
        }
        #expect(preview.entries == 3 && flow.canImport && !flow.canRetry && flow.retriesLeft == 2)
        #expect(setup.held.requests.count == 2)
    }

    @Test("Import tapped twice in one turn: one import, and never said to have failed while it is saved")
    func tappedTwice() async throws {
        let setup = try await Setup()
        setup.readsBack()
        let flow = try await setup.preview()
        flow.start()
        #expect(flow.step == .running(.importing) && !flow.canClose)
        flow.start()
        await setup.held.started()
        #expect(flow.step == .running(.saving))
        setup.held.end(.success(SaveStateTests.landed))
        await flow.task?.value
        guard case .ended(.imported) = flow.step else {
            Issue.record("\(flow.step)")
            return
        }
        #expect(setup.held.requests.count == 1 && Self.count("Three", setup) == [1, 1])
    }

    @Test("The app was left in the turn of the tap on Import: back to the file, and nothing comes over that screen")
    func leftAtOnce() async throws {
        let setup = try await Setup()
        let flow = try await setup.preview()
        flow.start()
        Self.leave(setup)
        await flow.task?.value
        for _ in 0..<20 { await Task.yield() }
        #expect(flow.step == .source && flow.problem == .closedOnLeaving)
        #expect(setup.held.requests.isEmpty && !setup.unlock.hasUnsavedChanges)
    }
}
