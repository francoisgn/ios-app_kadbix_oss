// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit
import SwiftUI
import Testing
@testable import Kadbix

/// LOT-041 part 3: what may happen to a save under way. The write itself is played by a test, so each moment is reached
/// without waiting for it.
@MainActor
@Suite("Save state", .timeLimit(.minutes(2)))
struct SaveStateTests {
    /// A save that starts, then ends when and as the test says.
    final class HeldSave: @unchecked Sendable {
        private let lock = NSLock()
        private var _requests: [VaultSaveRequest] = []
        private var _controls: [SaveControl] = []
        var requests: [VaultSaveRequest] { lock.withLock { _requests } }
        var controls: [SaveControl] { lock.withLock { _controls } }
        private let begun = TestEvent()
        private let gate = AsyncStream<Result<VaultFingerprint, VaultWriteError>>.makeStream()

        func run(_ request: VaultSaveRequest, _ control: SaveControl) async -> Result<VaultFingerprint, VaultWriteError> {
            lock.withLock {
                _requests.append(request)
                _controls.append(control)
            }
            begun.signal()
            for await result in gate.stream { return result }
            return .failure(.access(.failed("the test ended")))
        }

        func end(_ result: Result<VaultFingerprint, VaultWriteError>) { gate.continuation.yield(result) }

        /// Waits until `count` saves have started.
        @MainActor
        func started(_ count: Int = 1) async {
            if await !begun.wait(for: count) { Issue.record("save number \(count) never started") }
        }
    }

    static let file = URL(filePath: "/tmp/kadbix-save-state.kdbx")
    static let row = UUID()
    /// The file as a save that landed leaves it.
    static let landed = VaultFingerprint(contents: Data("new".utf8), modificationDate: nil)

    static func opened(_ held: HeldSave, keepRunning: @escaping UnlockModel.KeepRunning = { _ in {} }) async throws -> UnlockModel {
        let database = try UnlockModelTests.database()
        let model = UnlockModel(
            open: { _, _ in .success(.inMemory(database)) }, save: { await held.run($0, $1) }, keepRunning: keepRunning)
        model.choose(file)
        model.unlock()
        await model.openTask?.value
        try edit(model, "Edited")
        return model
    }

    static func edit(_ model: UnlockModel, _ name: String) throws {
        var root = try #require(model.database?.root)
        root.name = name
        try model.update(root)
    }

    @Test("While a save runs the vault cannot be edited, an editor cannot be done, and a second save is not started")
    func exclusive() async throws {
        let held = HeldSave()
        let model = try await Self.opened(held)
        let root = try #require(model.database?.root)
        let draft = try #require(model.newEntryDraft(in: root.uuid))
        let editor = EntryEditorModel(draft: draft, unlock: model)
        editor.draft.title.text = "New"
        let groupEditor = GroupEditorModel(group: root, unlock: model)
        groupEditor.name = "Other"
        #expect(editor.canSave && groupEditor.canSave)
        let save = Task { await model.save(for: Self.row) }
        await held.started()
        #expect(model.isSaving)
        #expect(!model.isEditable(root.uuid))
        #expect(model.newEntryDraft(in: root.uuid) == nil)
        #expect(!editor.canSave && !groupEditor.canSave)
        #expect(try !model.apply(draft))
        try Self.edit(model, "Refused")
        #expect(model.database?.root.name == "Edited")
        #expect(await model.save(for: Self.row) == .alreadySaving)
        #expect(held.requests.count == 1)
        held.end(.success(Self.landed))
        #expect(await save.value == .saved(Self.file))
        #expect(!model.isSaving && !model.hasUnsavedChanges)
        #expect(model.saving?.fingerprint == Self.landed)
        #expect(model.isEditable(root.uuid))
        #expect(editor.canSave, "the editor kept what was typed")
    }

    @Test("The save takes what was recorded at open: the edited database, the row, the key's context, the presenter")
    func request() async throws {
        let held = HeldSave()
        let model = try await Self.opened(held)
        let save = Task { await model.save(for: Self.row) }
        await held.started()
        let request = try #require(held.requests.first)
        #expect(request.database.root.name == "Edited")
        #expect(request.vault == Self.row)
        #expect(request.url == Self.file)
        #expect(request.context.fingerprint == model.saving?.fingerprint)
        #expect(request.presenter === model.presenter)
        #expect(request.backups == VaultBackupFolder.root)
        held.end(.success(Self.landed))
        _ = await save.value
    }

    @Test("Every failure keeps the edit and Save, and is said once; the next save may land", arguments: SaveMessageTests.errors)
    func failure(error: VaultWriteError) async throws {
        let held = HeldSave()
        let model = try await Self.opened(held)
        let before = model.saving?.fingerprint
        held.end(.failure(error))
        #expect(await model.save(for: Self.row) == .failed(error))
        #expect(model.saveFailure == .init(problem: .write(error), vault: model.title, row: Self.row, lockedMeanwhile: false))
        #expect(model.hasUnsavedChanges && !model.isSaving)
        #expect(model.database?.root.name == "Edited")
        #expect(model.saving?.fingerprint == before)
        held.end(.success(Self.landed))
        #expect(await model.save(for: Self.row) == .saved(Self.file))
        #expect(model.saveFailure == nil)
        #expect(!model.hasUnsavedChanges)
    }

    @Test("Another file chosen and opened during a save: it opens at once and has its own save")
    func anotherFileDuringSave() async throws {
        let held = HeldSave()
        let model = try await Self.opened(held)
        let first = Task { await model.save(for: Self.row) }
        await held.started()
        let other = URL(filePath: "/tmp/kadbix-save-state-other.kdbx")
        model.choose(other)
        model.unlock()
        await model.openTask?.value
        #expect(model.opens == 2)
        try Self.edit(model, "Other vault")
        #expect(!model.isSaving)
        held.end(.success(Self.landed))
        #expect(await first.value == .saved(Self.file))
        #expect(model.hasUnsavedChanges, "the first vault's save is not the second's")
        #expect(model.lateSave == nil, "the second vault's unlock screen would say it was saved")
        let second = Task { await model.save(for: UUID()) }
        await held.started(2)
        #expect(held.requests.last?.url == other)
        held.end(.success(Self.landed))
        #expect(await second.value == .saved(other))
    }

    @Test("Stop is offered until the replace starts; a save that landed clears what was heard of the file before it")
    func replaceStarts() async throws {
        let held = HeldSave()
        let model = try await Self.opened(held)
        model.fileChangedElsewhere = true
        let save = Task { await model.save(for: Self.row) }
        await held.started()
        #expect(model.canStopSaving)
        #expect(try #require(held.controls.first).beginReplace())
        await StorageTests.until("the replace is known") { !model.canStopSaving }
        #expect(!model.canStopSaving)
        #expect(model.isSaving)
        held.end(.success(Self.landed))
        _ = await save.value
        #expect(!model.fileChangedElsewhere)
    }

    @Test("After a failure that the next save would meet too, no screen advises Save, until a save lands or the vault locks",
          arguments: SaveMessageTests.errors)
    func nextSaveWouldFail(error: VaultWriteError) async throws {
        let held = HeldSave()
        let model = try await Self.opened(held)
        held.end(.failure(error))
        _ = await model.save(for: Self.row)
        model.saveFailureShown()
        #expect(model.nextSaveWouldFail == !error.canBeRetried)
        held.end(.success(Self.landed))
        _ = await model.save(for: Self.row)
        #expect(!model.nextSaveWouldFail)
        try Self.edit(model, "Again")
        held.end(.failure(error))
        _ = await model.save(for: Self.row)
        model.lock()
        #expect(!model.nextSaveWouldFail)
    }

    @Test("Whether the vault can be saved is known before the save: not from KDBX 3.1, nor with a cipher that is only read")
    func writableFormat() async throws {
        for (change, expected) in [
            ({ _ in }, true),
            ({ $0.formatVersion = FormatVersion(major: 3, minor: 1) }, false),
            ({ $0.saveSettings = nil }, false)
        ] as [((inout Database) -> Void, Bool)] {
            var database = try UnlockModelTests.database()
            change(&database)
            let opened = OpenedVault.inMemory(database)
            let model = UnlockModel { _, _ in .success(opened) }
            #expect(!model.canBeSaved)
            model.choose(Self.file)
            model.unlock()
            await model.openTask?.value
            #expect(model.canBeSaved == expected)
        }
    }

    // MARK: The control

    @Test("Stop and replace exclude each other: whoever comes first wins, and the previous bytes may still be put back")
    func control() {
        let log = EventLog()
        let replacing = SaveControl(onReplace: { log.add("replacing") })
        #expect(replacing.beginReplace())
        #expect(!replacing.stop())
        #expect(!replacing.isStopped)
        #expect(replacing.beginReplace())
        #expect(log.events == ["replacing"])
        let stopped = SaveControl(onReplace: { log.add("never") })
        #expect(stopped.stop(.timeUp))
        #expect(!stopped.stop(.user), "the first one is the reason")
        #expect(stopped.stopReason == .timeUp)
        #expect(stopped.isStopped)
        #expect(!stopped.beginReplace())
        #expect(!stopped.willWait(with: NSFileCoordinator()))
        #expect(log.events == ["replacing"])
    }

    @Test("Stopped before it starts: the key derivation is given up, the file is not even waited for")
    func stoppedBeforeTheKey() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let url = try VaultOpenTests.vault(sandbox)
        let model = try await VaultOpenTests.opened(url)
        let request = VaultSaveRequest(
            database: try #require(model.database), context: try #require(model.saving), url: url, presenter: nil, vault: Self.row,
            backups: sandbox.folder.appending(path: "Backups"))
        let control = SaveControl()
        control.stop()
        #expect(await VaultSaveQueue.run(request, control).failureValue == .serialization(.cancelled))
    }

    @Test("Stop frees the save's thread while another program still holds the file: the next save does not wait for it")
    func stopFreesTheThread() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let url = try VaultOpenTests.vault(sandbox)
        let other = try await OtherWriter(holding: url)
        let control = SaveControl()
        let log = EventLog()
        DispatchQueue.global().async {
            let file = CoordinatedVaultFile(url: url, presenter: nil, exclusion: SaveExclusion(), control: control)
            log.add("waiting")
            try? file.withExclusiveAccess { () throws(VaultWriteError) in log.add("granted") }
            log.add("ended")
        }
        try #require(await log.wait(for: "waiting"))
        try await Task.sleep(for: .seconds(StorageTests.pause))
        control.stop()
        for _ in 0..<250 where !log.events.contains("ended") { try await Task.sleep(for: .milliseconds(20)) }
        #expect(log.events == ["waiting", "ended"], "the other program still holds the file")
        #expect(await other.finish())
    }

    @Test("Stopped after the comparison, with the file in hand: the vault file is not replaced")
    func stoppedInsideTheAccess() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let url = try VaultOpenTests.vault(sandbox)
        let original = try Data(contentsOf: url)
        let control = SaveControl()
        let error = await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                let file = CoordinatedVaultFile(url: url, presenter: nil, control: control)
                let result = Result { () throws(VaultWriteError) in
                    try file.withExclusiveAccess { () throws(VaultWriteError) in
                        control.stop()
                        do throws(VaultStorageError) { try file.replace(with: Data("new".utf8)) } catch { throw .replace(error) }
                    }
                }
                continuation.resume(returning: result.failureValue)
            }
        }
        #expect(error == .replace(.failed("stopped")))
        #expect(try Data(contentsOf: url) == original)
    }
}
