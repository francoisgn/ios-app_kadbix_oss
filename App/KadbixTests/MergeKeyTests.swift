// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit
import Testing
@testable import Kadbix

/// LOT-042 (#41): the file has another password or key file than the open vault. Which key the merge is saved with, and what this
/// device remembers of it.
@MainActor
@Suite("Merge: another key", .timeLimit(.minutes(2)))
struct MergeKeyTests {
    typealias Setup = MergeSetup

    /// What another device does to the file while the merge is saved: nothing, a change, or a change and another key.
    enum Again: CaseIterable, Sendable { case never, sameKey, anotherKey }

    @Test("Saved with a new key file, also when the file changed again in between: the last one is remembered, no older one",
          arguments: Again.allCases)
    func newKeyFile(changesAgain: Again) async throws {
        let setup = try await Setup()
        _ = try #require(setup.row)
        let (old, new) = (try setup.sandbox.file("old.key"), try setup.sandbox.file("new.key"))
        await setup.session.vaults.rememberKeyFile(old, of: setup.url)
        let theirs = try setup.theirs(password: "new") { try MergeSetup.rename("Two", "Theirs", in: &$0) }
        let newer = try setup.sandbox.file("newer.key")
        let rekeyed = try MergeSetup.version(theirs.database, "rekeyed", password: "newer")
        setup.file.holds(.failure(.wrongPassword), changesAgain == .anotherKey ? .failure(.wrongPassword) : .success(theirs))
        setup.session.merges.openFile = { _, typed in
            if typed.keyFile == new { return .success(theirs) }
            return typed.keyFile == newer ? .success(rekeyed) : .failure(.wrongPassword)
        }
        let flow = try await setup.meetConflict()
        flow.setKeyFile(new)
        flow.unlockFile()
        await flow.task?.value
        flow.merge()
        await setup.held.started(2)
        if changesAgain != .never {
            setup.held.end(.failure(MergeSetup.conflict))
            await StorageTests.until("the second comparison") { flow.hasChangedAgain && flow.step != .reading }
            #expect(!flow.canSwipeAway, "what was decided would go")
            if changesAgain == .anotherKey {
                #expect(flow.step == .locked(nil), "its key is asked for again")
                flow.setKeyFile(newer)
                flow.unlockFile()
                await flow.task?.value
            }
            flow.merge()
            await setup.held.started(3)
        }
        setup.held.end(.success(SaveStateTests.landed))
        await flow.task?.value
        let last = changesAgain == .anotherKey ? newer : new
        #expect(setup.unlock.keyFileURL == last)
        let record = try #require(setup.session.openRow)
        #expect(await setup.session.vaults.keyFile(for: record) == .found(last))
    }

    @Test("Locked while the merge is saved with the new key: the device forgets the old one all the same")
    func newKeyAfterALock() async throws {
        let setup = try await Setup()
        let row = try #require(setup.row)
        let old = try setup.sandbox.file("old.key")
        await setup.session.vaults.rememberKeyFile(old, of: setup.url)
        setup.unlock.setKeyFile(old)
        _ = setup.session.vaults.enableBiometrics("old", for: row)
        let theirs = try setup.theirs(password: "new") { try MergeSetup.rename("Two", "Theirs", in: &$0) }
        setup.file.holds(.failure(.wrongPassword))
        setup.session.merges.openFile = { _, _ in .success(theirs) }
        let flow = try await setup.meetConflict()
        flow.password = "new"
        flow.unlockFile()
        await flow.task?.value
        #expect(!flow.canSwipeAway, "the key would have to be typed again")
        flow.merge()
        await setup.held.started(2)
        setup.session.deviceLocked()
        setup.unlock.biometryKind = .faceID
        setup.held.end(.success(SaveStateTests.landed))
        await StorageTests.until("the old password is forgotten") { setup.session.openRow?.biometrics == nil }
        #expect(setup.unlock.keyFileURL == nil && setup.session.openRow?.keyFileBookmark == nil && setup.unlock.biometryKind == nil)
    }

    @Test("Another vault is on screen when that save lands: its key file stays, and only the saved vault's is forgotten")
    func newKeyOfAnotherVault() async throws {
        let setup = try await Setup()
        let row = try #require(setup.row)
        await setup.session.vaults.rememberKeyFile(try setup.sandbox.file("old.key"), of: setup.url)
        _ = setup.session.vaults.enableBiometrics("old", for: row)
        let theirs = try setup.theirs(password: "new") { try MergeSetup.rename("Two", "Theirs", in: &$0) }
        setup.file.holds(.failure(.wrongPassword))
        setup.session.merges.openFile = { _, _ in .success(theirs) }
        let flow = try await setup.meetConflict()
        flow.unlockFile()
        await flow.task?.value
        flow.merge()
        await setup.held.started(2)
        setup.session.deviceLocked()
        let own = try setup.sandbox.file("other.key")
        setup.session.path = []
        setup.session.picked(try setup.sandbox.file("Other.kdbx"))
        setup.unlock.setKeyFile(own)
        setup.held.end(.success(SaveStateTests.landed))
        let saved = { setup.session.vaults.library.records.first { $0.id == row } }
        await StorageTests.until("the old password is forgotten") { saved()?.biometrics == nil }
        #expect(saved() != nil && saved()?.keyFileBookmark == nil)
        #expect(setup.unlock.keyFileURL == own)
    }

    @Test("What is typed goes when the app leaves, and with the merge; a swipe does not take it")
    func typedKey() async throws {
        let setup = try await Setup()
        setup.file.holds(.failure(.wrongPassword))
        let flow = try await setup.meetConflict()
        #expect(flow.canSwipeAway)
        flow.password = "typed"
        #expect(!flow.canSwipeAway)
        setup.leave()
        #expect(flow.password.isEmpty)
        setup.comeBack()
        flow.password = "typed"
        flow.setKeyFile(setup.url)
        flow.dismiss()
        #expect(flow.password.isEmpty && flow.keyFile == nil)
    }

    @Test("The password was changed elsewhere, twice, whatever the dates say: each merge keeps the key the file has then",
          arguments: [Int64(2), 101])
    func newKeyWhateverTheDates(second: Int64) async throws {
        let setup = try await Setup(edits: false)
        var opened = try #require(setup.unlock.database)
        opened.meta.masterKeyChanged = KDBXTimestamp(secondsSinceYearOne: 100)
        setup.unlock.commit(opened)
        setup.unlock.saving?.base = opened
        setup.file.holds(.failure(.wrongPassword))
        for (turn, date) in [1, second].enumerated() {
            try setup.rename(turn == 0 ? "One" : "Mine", turn == 0 ? "Mine" : "Mine again")
            let theirs = try setup.theirs("file \(turn)", password: "key \(turn)") {
                $0.meta.masterKeyChanged = KDBXTimestamp(secondsSinceYearOne: date)
            }
            setup.session.merges.openFile = { _, _ in .success(theirs) }
            let flow = try await setup.meetConflict()
            flow.unlockFile()
            await flow.task?.value
            flow.merge()
            await setup.held.started(2 * turn + 2)
            #expect(setup.held.requests.last?.context.key.rawKey == theirs.saving.key.rawKey, "merge \(turn)")
            setup.held.end(.success(SaveStateTests.landed))
            await flow.task?.value
            #expect(setup.unlock.saving?.key.rawKey == theirs.saving.key.rawKey)
        }
    }

    @Test("A key that did not open the file is not remembered, when the vault's own opens it at the next try")
    func failedKeyIsForgotten() async throws {
        let setup = try await Setup()
        let own = try setup.sandbox.file("own.key")
        setup.unlock.setKeyFile(own)
        setup.file.holds(.failure(.wrongPassword), .success(try setup.plainVersion()))
        setup.session.merges.openFile = { _, _ in .failure(.unreadable) }
        let flow = try await setup.meetConflict()
        flow.setKeyFile(try setup.sandbox.file("unrelated.key"))
        flow.unlockFile()
        await flow.task?.value
        #expect(flow.step == .failed(.open(.unreadable)))
        flow.tryAgain()
        await flow.task?.value
        flow.merge()
        await setup.held.started(2)
        setup.held.end(.success(SaveStateTests.landed))
        await flow.task?.value
        #expect(!setup.unlock.hasUnsavedChanges && setup.unlock.keyFileURL == own)
    }

    @Test("A vault that gets its row during the save: the new key file is remembered for it")
    func newKeyWithoutARow() async throws {
        let setup = try await Setup()
        let new = try setup.sandbox.file("new.key")
        let theirs = try setup.theirs(password: "new") { try MergeSetup.rename("Two", "Theirs", in: &$0) }
        setup.file.holds(.failure(.wrongPassword))
        setup.session.merges.openFile = { _, _ in .success(theirs) }
        let flow = try await setup.meetConflict()
        setup.session.vaults.remove(try #require(setup.row))
        #expect(setup.session.openRow == nil)
        flow.setKeyFile(new)
        flow.unlockFile()
        await flow.task?.value
        flow.merge()
        await setup.held.started(2)
        setup.held.end(.success(SaveStateTests.landed))
        await flow.task?.value
        #expect(setup.unlock.keyFileURL == new && setup.session.openRow?.keyFileBookmark != nil)
    }
}
