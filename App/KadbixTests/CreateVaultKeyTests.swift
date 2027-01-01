// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit
import Testing
@testable import Kadbix

/// The key of a vault being created (#408): a lock or Cancel erases it at once, whatever the storage service does, and an
/// answer that comes later opens nothing.
@MainActor
@Suite("Create a vault: its key", .timeLimit(.minutes(2)))
struct CreateVaultKeyTests {
    /// The app's own preparation, and whether the key it made is still anywhere in memory. It does not keep that key.
    final class WatchedKey: @unchecked Sendable {
        private let lock = NSLock()
        private weak var secret: SecretBytes?
        let made = TestEvent()
        var isInMemory: Bool { lock.withLock { secret != nil } }

        func prepare(
            _ request: CreateVaultModel.Request, _ control: SaveControl
        ) async -> Result<CreateVaultModel.Prepared, CreateVaultModel.Failure> {
            let result = await CreateVaultTests.prepareLight(request, control)
            watch(request.key)
            made.signal()
            return result
        }

        private func watch(_ holder: NewVaultKey) {
            guard let key = holder.take() else { return }
            lock.withLock { secret = key.secret }
            if !holder.hold(key) { Issue.record("erased before the test did") }
        }
    }

    enum Ending: CaseIterable, Sendable { case lock, cancel, lockAfterLeaving }

    static func end(_ model: CreateVaultModel, _ ending: Ending, _ key: WatchedKey) {
        switch ending {
        case .lock: model.lock()
        case .cancel: model.stop()
        case .lockAfterLeaving:
            model.leave()
            #expect(model.isBusy && model.holdsSecret && key.isInMemory, "leaving the app stops nothing once the key is made")
            model.lock()
        }
    }

    @Test("The read-back waits for a save that does not end: the key goes at once, the late answer opens nothing, the file is kept",
          arguments: Ending.allCases)
    func stuckReadBack(_ ending: Ending) async throws {
        let bench = try CreateVaultTests.Bench()
        let key = WatchedKey()
        let held = TestEvent(), waiting = TestEvent(), answered = TestEvent()
        let saveEnds = Meeting("the end of the stuck save")
        // Also when the test fails before that.
        defer { saveEnds.signal() }
        let exclusion = SaveExclusion(onWait: { waiting.signal() })
        DispatchQueue.global().async {
            do throws(VaultWriteError) {
                try exclusion.run { () throws(VaultWriteError) in
                    held.signal()
                    saveEnds.wait()
                }
            } catch {
                Issue.record("no exclusion: \(error)")
            }
        }
        #expect(await held.wait())
        let model = bench.model(prepare: { await key.prepare($0, $1) }, check: { url, prepared, control in
            let result = await CreateVaultModel.checkFile(url, prepared, control, exclusion: exclusion)
            answered.signal()
            return result
        })
        CreateVaultTests.fill(model)
        await CreateVaultTests.encrypted(model)
        let file = try #require(model.temporaryFile)
        let url = bench.sandbox.folder.appending(path: file.lastPathComponent)
        try FileManager.default.moveItem(at: file, to: url)
        model.isChoosingPlace = false
        model.placed(.success(url))
        #expect(await waiting.wait())
        #expect(model.step == .checking && key.isInMemory)
        Self.end(model, ending, key)
        #expect(!key.isInMemory, "erased at once, with the service still silent")
        await model.task?.value
        #expect(model.failure == .unchecked && model.step == .editing)
        #expect(model.holdsSecret == (ending == .cancel), "Cancel keeps what was typed")
        saveEnds.signal()
        #expect(await answered.wait())
        #expect(model.failure == .unchecked && model.step == .editing && bench.created.isEmpty)
        _ = try await UnlockModel.openFile(url, credentials: .init(password: "correct horse")).get()
    }

    @Test("The encryption is done and the question's alert still goes away: the key goes at once, no file is made",
          arguments: Ending.allCases)
    func beforeTheDialog(_ ending: Ending) async throws {
        let bench = try CreateVaultTests.Bench()
        let key = WatchedKey()
        // Longer than the test: nothing waits for its end.
        let model = bench.model(prepare: { await key.prepare($0, $1) }, pause: .seconds(600))
        model.create()
        model.createWithoutPassword(.opensForAnyone)
        #expect(await key.made.wait())
        #expect(model.step == .encrypting && key.isInMemory)
        Self.end(model, ending, key)
        #expect(!key.isInMemory)
        await model.task?.value
        #expect(model.step == .editing && model.failure == nil && !model.isChoosingPlace && !model.holdsSecret)
        #expect(bench.leftovers().isEmpty && bench.created.isEmpty)
    }

    /// A creation that ends with nobody having used the key. The last two: what the storage service made of the file.
    enum Unused: CaseIterable, Sendable { case dialogCancelled, notPlaced, otherContents, cutShort }

    @Test("The dialog cancelled or refused, or a file that is not the vault's: the key goes with the creation", arguments: Unused.allCases)
    func endedUnused(_ unused: Unused) async throws {
        let bench = try CreateVaultTests.Bench()
        let key = WatchedKey()
        let model = bench.model(prepare: { await key.prepare($0, $1) })
        CreateVaultTests.fill(model)
        await CreateVaultTests.encrypted(model)
        #expect(model.step == .choosingPlace && key.isInMemory)
        let expected: CreateVaultModel.Failure?
        switch unused {
        case .dialogCancelled:
            expected = nil
            model.isChoosingPlace = false
            model.placeCancelled()
        case .notPlaced:
            expected = .notPlaced(.noSpace)
            model.isChoosingPlace = false
            model.placed(.failure(CocoaError(.fileWriteOutOfSpace)))
        case .otherContents:
            expected = .engine(.otherContents)
            _ = try await bench.place(model) { _ in Data("a text".utf8) }
        case .cutShort:
            expected = .engine(.incomplete(removed: true))
            _ = try await bench.place(model) { $0.prefix(200) }
        }
        #expect(!key.isInMemory)
        #expect(model.failure == expected && model.step == .editing && bench.created.isEmpty)
    }

    @Test("A lock while the dialog is up: the key goes at once, and the file that lands is not opened")
    func lockWhileChoosing() async throws {
        let bench = try CreateVaultTests.Bench()
        let key = WatchedKey()
        let model = bench.model(prepare: { await key.prepare($0, $1) })
        CreateVaultTests.fill(model)
        await CreateVaultTests.encrypted(model)
        #expect(model.isChoosingPlace && key.isInMemory)
        model.lock()
        #expect(!key.isInMemory && model.step == .choosingPlace, "the dialog is still up")
        _ = try await bench.place(model)
        #expect(model.failure == .unchecked && bench.created.isEmpty)
    }

    @Test("Erased before the key is made, or before it is used: no vault, and nothing is kept")
    func erasedFirst() async throws {
        let bench = try CreateVaultTests.Bench()
        let early = CreateVaultModel.Request(name: "Test", password: "correct horse", keyFile: nil)
        early.key.erase()
        guard case .failure(.unchecked) = await CreateVaultTests.prepareLight(early, SaveControl()) else {
            Issue.record("a vault was made")
            return
        }
        #expect(early.key.isErased)
        let request = CreateVaultModel.Request(name: "Test", password: "correct horse", keyFile: nil)
        let prepared = try await CreateVaultTests.prepareLight(request, SaveControl()).get()
        let url = bench.sandbox.folder.appending(path: "Test.kdbx")
        try prepared.file.contents.write(to: url)
        prepared.key.erase()
        guard case .failure(.unchecked) = await CreateVaultModel.checkFile(url, prepared, SaveControl()) else {
            Issue.record("a vault was opened")
            return
        }
        #expect(try Data(contentsOf: url) == prepared.file.contents)
    }
}
