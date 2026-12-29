// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit
import Testing
@testable import Kadbix

/// #252: the import's save and its check, each way they can end. The write is played (`SaveStateTests.HeldSave`), and so is
/// the file read again.
@MainActor
@Suite("Import: save and check", .timeLimit(.minutes(2)))
struct ImportSaveTests {
    // MARK: The save does not land

    nonisolated static let other = VaultFingerprint(contents: Data("other".utf8), modificationDate: nil)
    nonisolated static let failures: [VaultWriteError] = [
        .conflict(found: other), .access(.unavailable), .backup(.noSpace), .serialization(.noSettings),
        .readBack(.mismatch(previousIntact: true)), .replace(.tooLarge)
    ]

    @Test("The save fails and the file is as it was: so is the vault, nothing is left to save, and only the import says it",
          arguments: failures)
    func saveFails(error: VaultWriteError) async throws {
        let setup = try await Setup()
        setup.readsBack()
        let before = setup.titles()
        let flow = try await setup.preview()
        flow.start()
        await setup.held.started()
        #expect(flow.step == .running(.saving) && !flow.canClose)
        #expect(setup.unlock.toldByImport == setup.unlock.opens, "no alert of this save under the sheet")
        #expect(setup.titles().contains("Three"))
        setup.held.end(.failure(error))
        await flow.task?.value
        #expect(flow.step == .ended(.notImported(.save(.write(error)))))
        #expect(setup.titles() == before)
        #expect(!setup.unlock.hasUnsavedChanges && setup.unlock.unread == nil)
        #expect(setup.recorded == nil, "the next launch has nothing to say")
        #expect(!setup.unlock.nextSaveWouldFail && !setup.unlock.refusedForSize)
        // Then again, with the same choices.
        #expect(setup.imports.unavailable == nil)
        flow.startOver()
        #expect(flow.canImport)
        flow.start()
        await setup.held.started(2)
        setup.held.end(.success(SaveStateTests.landed))
        await flow.task?.value
        guard case .ended(.imported) = flow.step else {
            Issue.record("\(flow.step)")
            return
        }
    }

    @Test("The file may hold the import, or neither version: the import stays, not saved, and the alert of the save tells",
          arguments: [VaultWriteError.readBack(.unreadable(.unavailable)), .readBack(.mismatch(previousIntact: false))])
    func saveInDoubt(error: VaultWriteError) async throws {
        let setup = try await Setup()
        let flow = try await setup.preview()
        flow.start()
        await setup.held.started()
        setup.held.end(.failure(error))
        await flow.task?.value
        #expect(setup.flow == nil, "the sheet leaves the screen to the alert")
        #expect(setup.unlock.hasUnsavedChanges)
        #expect(setup.unlock.saveFailure?.problem == .write(error))
        #expect(setup.titles().contains("Three"))
    }

    @Test("Stopped by the user before the file was replaced: the vault is as before")
    func stopped() async throws {
        let setup = try await Setup()
        let before = setup.titles()
        let flow = try await setup.preview()
        flow.start()
        await setup.held.started()
        #expect(flow.canStop)
        flow.stop()
        await flow.task?.value
        #expect(flow.step == .ended(.notImported(.stopped)))
        #expect(setup.titles() == before && !setup.unlock.hasUnsavedChanges)
        setup.held.end(.success(SaveStateTests.landed))
    }

    // MARK: The check

    /// Runs an import to its end, each save landing.
    static func run(_ setup: Setup, saves: Int, _ action: () -> Void) async throws {
        action()
        let already = setup.held.requests.count
        for number in 1...saves {
            await setup.held.started(already + number)
            setup.held.end(.success(SaveStateTests.landed))
        }
        await setup.flow?.task?.value
    }

    @Test("A copy that differs in the file is removed, the file saved again; Retry brings it, in the same group, with a new identifier")
    func mismatchThenRetry() async throws {
        let setup = try await Setup()
        setup.readsBack { count, vault in if count == 1 { Self.tamper("Three", in: &vault) } }
        let flow = try await setup.preview()
        flow.groupName = "Here"
        try await Self.run(setup, saves: 2) { flow.start() }
        #expect(flow.step == .ended(.differing(ImportReport(imported: 2, group: "Here", missing: ["Three"]))))
        #expect(!setup.titles().contains("Three") && setup.titles().contains("Two"))
        let written = ImportFixture.allTitles(setup.held.requests.last?.database)
        #expect(!written.contains("Three"), "the removal was saved")
        #expect(!setup.unlock.hasUnsavedChanges && flow.canRetry)
        try await Self.run(setup, saves: 1) { flow.retry() }
        #expect(flow.step == .ended(.imported(ImportReport(imported: 3, group: "Here"))))
        let here = try #require(setup.unlock.database?.root.groups.filter { $0.name.hasPrefix("Here") })
        #expect(here.count == 1)
        #expect(here.first?.groups.map(\.name) == ["Sub"])
        #expect(ImportFixture.titles(here.first?.groups.first) == ["Three"])
        #expect(here.first?.groups.first?.entries.first?.uuid != setup.source.root.groups.first?.entries.first?.uuid)
    }

    @Test("Retry works twice at most, then says what is missing")
    func retriesEnd() async throws {
        let setup = try await Setup()
        setup.readsBack { _, vault in Self.tamper("Three", in: &vault) }
        let flow = try await setup.preview()
        try await Self.run(setup, saves: 2) { flow.start() }
        for _ in 0..<2 {
            #expect(flow.canRetry)
            try await Self.run(setup, saves: 2) { flow.retry() }
        }
        #expect(!flow.canRetry)
        guard case .ended(.differing(let report)) = flow.step else {
            Issue.record("\(flow.step)")
            return
        }
        #expect(report.imported == 2 && report.missing == ["Three"])
        flow.retry()
        #expect(setup.held.requests.count == 6)
    }

    @Test("A retry whose save fails keeps what the first import brought, and says why")
    func retryFails() async throws {
        let setup = try await Setup()
        setup.readsBack { count, vault in if count == 1 { Self.tamper("Three", in: &vault) } }
        let flow = try await setup.preview()
        try await Self.run(setup, saves: 2) { flow.start() }
        let after = setup.titles()
        flow.retry()
        await setup.held.started(3)
        setup.held.end(.failure(.access(.unavailable)))
        await flow.task?.value
        guard case .ended(.differing(let report)) = flow.step else {
            Issue.record("\(flow.step)")
            return
        }
        #expect(report.imported == 2 && report.missing == ["Three"])
        #expect(report.retryFailure == .save(.write(.access(.unavailable))))
        #expect(setup.titles() == after && !setup.unlock.hasUnsavedChanges)
    }

    @Test("The copies that differ are removed, and that save fails: said, no Retry on top of unsaved changes")
    func removalNotSaved() async throws {
        let setup = try await Setup()
        setup.readsBack { _, vault in Self.tamper("Three", in: &vault) }
        let flow = try await setup.preview()
        flow.start()
        await setup.held.started()
        setup.held.end(.success(SaveStateTests.landed))
        await setup.held.started(2)
        setup.held.end(.failure(.access(.unavailable)))
        await flow.task?.value
        guard case .ended(.differing(let report)) = flow.step else {
            Issue.record("\(flow.step)")
            return
        }
        #expect(report.removalUnsaved && !flow.canRetry)
        #expect(setup.unlock.hasUnsavedChanges && !setup.unlock.unreadFailures.isEmpty)
        #expect(!setup.titles().contains("Three"))
        // Its alert would take the sheet away: only once the sheet is gone.
        #expect(setup.unlock.unread == nil)
        flow.dismiss()
        #expect(setup.unlock.saveFailure?.problem == .write(.access(.unavailable)))
    }

    @Test("Saved, but the file cannot be read again: said so, and checked later")
    func unchecked() async throws {
        let setup = try await Setup()
        setup.imports.readBack = { _, _ in nil }
        let flow = try await setup.preview()
        try await Self.run(setup, saves: 1) { flow.start() }
        guard case .ended(.unchecked(let report)) = flow.step else {
            Issue.record("\(flow.step)")
            return
        }
        #expect(report.imported == 3 && !setup.unlock.hasUnsavedChanges)
        #expect(setup.titles().contains("Three"))
        flow.checkAgain()
        await flow.task?.value
        #expect(flow.step == .ended(.unchecked(report)))
    }
}
