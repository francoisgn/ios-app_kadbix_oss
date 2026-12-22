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
        private var _onMain: [Bool] = []
        var requests: [VaultSaveRequest] { lock.withLock { _requests } }
        private let gate = AsyncStream<Result<VaultFingerprint, VaultWriteError>>.makeStream()

        func run(_ request: VaultSaveRequest, _ control: SaveControl) async -> Result<VaultFingerprint, VaultWriteError> {
            lock.withLock { _requests.append(request) }
            for await result in gate.stream { return result }
            return .failure(.access(.failed("the test ended")))
        }

        func end(_ result: Result<VaultFingerprint, VaultWriteError>) { gate.continuation.yield(result) }

        @MainActor
        func started(_ count: Int = 1) async { while requests.count < count { await Task.yield() } }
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
        #expect(model.saveFailure == .init(error: error, vault: model.title, lockedMeanwhile: false))
        #expect(model.hasUnsavedChanges && !model.isSaving)
        #expect(model.database?.root.name == "Edited")
        #expect(model.saving?.fingerprint == before)
        held.end(.success(Self.landed))
        #expect(await model.save(for: Self.row) == .saved(Self.file))
        #expect(model.saveFailure == nil)
        #expect(!model.hasUnsavedChanges)
    }

    @Test("Locked during a save: the vault locks at once, the save goes on to its end and changes nothing on screen")
    func lockedDuringSave() async throws {
        let held = HeldSave()
        let model = try await Self.opened(held)
        let save = Task { await model.save(for: Self.row) }
        await held.started()
        model.lock()
        #expect(model.phase == .locked)
        #expect(model.database == nil && model.saving == nil)
        #expect(!model.isSaving && !model.canStopSaving)
        held.end(.success(Self.landed))
        #expect(await save.value == .saved(Self.file))
        #expect(model.phase == .locked)
        #expect(model.saving == nil && model.saveFailure == nil)
    }

    @Test("Locked during a save that then fails: said, with the edits lost")
    func lockedDuringFailedSave() async throws {
        let held = HeldSave()
        let model = try await Self.opened(held)
        let title = model.title
        let save = Task { await model.save(for: Self.row) }
        await held.started()
        model.lock()
        held.end(.failure(.replace(.noSpace)))
        #expect(await save.value == .failed(.replace(.noSpace)))
        #expect(model.saveFailure == .init(error: .replace(.noSpace), vault: title, lockedMeanwhile: true))
        #expect(!model.hasUnsavedChanges)
    }

    @Test("Unlocked again while its save still runs: the open waits for it, so it reads what was saved; Lock ends the wait")
    func reopenedDuringSave() async throws {
        let held = HeldSave()
        let model = try await Self.opened(held)
        let save = Task { await model.save(for: Self.row) }
        await held.started()
        model.lock()
        model.unlock()
        let stopped = model.openTask
        model.lock()
        await stopped?.value
        #expect(model.opens == 1)
        model.unlock()
        for _ in 0..<100 { await Task.yield() }
        #expect(model.phase == .opening)
        held.end(.success(Self.landed))
        _ = await save.value
        await model.openTask?.value
        #expect(model.opens == 2)
        // The save of the first open says nothing about the second.
        #expect(model.saving?.fingerprint != Self.landed)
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
        let second = Task { await model.save(for: UUID()) }
        await held.started(2)
        #expect(held.requests.last?.url == other)
        held.end(.success(Self.landed))
        #expect(await second.value == .saved(other))
    }

    @Test("In the background the save has its own task; when the time is up a save that has not replaced the file stops")
    func background() async throws {
        let held = HeldSave()
        var expire: (@MainActor @Sendable () -> Void)?
        var ended = 0
        let model = try await Self.opened(held, keepRunning: { expire = $0; return { ended += 1 } })
        let save = Task { await model.save(for: Self.row) }
        await held.started()
        #expect(ended == 0)
        let timeIsUp = try #require(expire)
        timeIsUp()
        #expect(await save.value == .stopped)
        #expect(ended == 1)
        #expect(model.hasUnsavedChanges)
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
        #expect(stopped.stop())
        #expect(stopped.isStopped)
        #expect(!stopped.beginReplace())
        #expect(!stopped.willWait(with: NSFileCoordinator()))
        #expect(log.events == ["replacing"])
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
