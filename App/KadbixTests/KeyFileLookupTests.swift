// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import Kadbix

/// LOT-023 part 2 (#32), review rounds 2 and 3: the remembered key file is looked up after the unlock screen shows;
/// these tests hold each lookup on a gate to land it at a chosen moment (chosen meanwhile, removed, failed unlock,
/// unlock running, other vault, timeout, cancellation).
@MainActor
@Suite("Key file lookup", .timeLimit(.minutes(1)))
struct KeyFileLookupTests {
    /// Holds each key-file resolution until the test releases it, one at a time.
    final class Gate: @unchecked Sendable {
        private let lock = NSLock()
        private var waiting: [CheckedContinuation<Void, Never>] = []
        private var released = 0

        func wait() async {
            await withCheckedContinuation { continuation in
                let resumeNow = lock.withLock { () -> Bool in
                    if released > 0 { released -= 1; return true }
                    waiting.append(continuation)
                    return false
                }
                if resumeNow { continuation.resume() }
            }
        }

        func release() {
            let next = lock.withLock { () -> CheckedContinuation<Void, Never>? in
                if waiting.isEmpty { released += 1; return nil }
                return waiting.removeFirst()
            }
            next?.resume()
        }
    }

    /// A session whose vault already remembers `a.key`; key-file lookups wait for the gate. `answer` overrides the
    /// resolution (nil: the real one).
    struct Gated {
        let session: VaultSession
        let vault: URL
        let key: URL
    }

    static func gatedSession(
        _ sandbox: VaultsModelTests.Sandbox, gate: Gate, opens: Bool = true,
        answer: VaultProbe.Resolution? = nil, openGate: Gate? = nil
    ) async throws -> Gated {
        let database = try UnlockModelTests.database()
        let vaults = VaultsModel(store: sandbox.store, resolver: { bookmark in
            await gate.wait()
            if let answer { return answer }
            return await VaultProbe.resolve(bookmark, limit: VaultProbeTests.patience)
        }, service: VaultsModelTests.patientService)
        let session = VaultSession(vaults: vaults, unlock: UnlockModel { _, credentials in
            if credentials.keyFile == nil { await openGate?.wait() }
            return opens || credentials.keyFile != nil ? .success(.inMemory(database)) : .failure(.wrongPassword)
        })
        let vault = try sandbox.file("A.kdbx")
        let key = try sandbox.file("a.key", bytes: 32)
        session.picked(vault)
        session.chooseKeyFile()
        session.picked(key)
        await VaultSessionTests.unlockAndWait(session)
        VaultSessionTests.lockAndLeave(session)
        return Gated(session: session, vault: vault, key: key)
    }

    @Test("A key file chosen, or removed, while the remembered one resolves is kept: the late one never overrides it")
    func userChoiceWins() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let gate = Gate()
        let gated = try await Self.gatedSession(sandbox, gate: gate)
        let (session, vault) = (gated.session, gated.vault)
        let other = try sandbox.file("other.key", bytes: 32)
        session.openNew()
        session.picked(vault)
        session.unlock.setKeyFile(other)
        gate.release()
        await session.keyFileLookup?.value
        #expect(session.unlock.keyFileURL == other)

        VaultSessionTests.lockAndLeave(session)
        session.openNew()
        session.picked(vault)
        session.unlock.setKeyFile(try sandbox.file("third.key", bytes: 32))
        session.unlock.setKeyFile(nil)  // "Remove Key File"
        gate.release()
        await session.keyFileLookup?.value
        #expect(session.unlock.keyFileURL == nil, "removed stays removed")
        #expect(!session.unlock.rememberedKeyFileMissing)
    }

    @Test("A failed unlock before the remembered key file arrived: it is still offered, the failure cleared")
    func offeredAfterFailure() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let gate = Gate()
        let gated = try await Self.gatedSession(sandbox, gate: gate, opens: false)
        let (session, vault, key) = (gated.session, gated.vault, gated.key)
        session.openNew()
        session.picked(vault)
        session.unlock.unlock()
        await session.unlock.openTask?.value
        #expect(session.unlock.phase == .failed(.wrongPassword))
        gate.release()
        await session.keyFileLookup?.value
        #expect(session.unlock.keyFileURL?.lastPathComponent == key.lastPathComponent)
        #expect(session.unlock.phase == .locked)
    }

    @Test("Another vault chosen meanwhile, or an unlock running: the late key file is not applied")
    func staleLookupIgnored() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let gate = Gate()
        let gated = try await Self.gatedSession(sandbox, gate: gate)
        let (session, vault) = (gated.session, gated.vault)
        session.openNew()
        session.picked(vault)
        let pending = session.keyFileLookup
        session.path = []
        session.openNew()
        let other = try sandbox.file("B.kdbx")
        session.picked(other)
        gate.release()
        await pending?.value
        #expect(session.unlock.fileURL == other)
        #expect(session.unlock.keyFileURL == nil)

        let model = UnlockModel { _, _ in
            try? await Task.sleep(for: .seconds(30))
            return .failure(.cancelled)
        }
        model.choose(vault)
        model.unlock()
        model.offerRememberedKeyFile(.found(other), for: vault)
        #expect(model.keyFileURL == nil, "not while opening")
        model.lock()
    }

    @Test("A key-file provider that times out says nothing; a new lookup cancels the pending one")
    func timeoutAndCancellation() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let gate = Gate()
        let gated = try await Self.gatedSession(sandbox, gate: gate, answer: .timedOut)
        let (session, vault) = (gated.session, gated.vault)
        session.openNew()
        session.picked(vault)
        gate.release()
        await session.keyFileLookup?.value
        #expect(session.unlock.keyFileURL == nil)
        #expect(!session.unlock.rememberedKeyFileMissing, "slow is not missing")

        session.path = []
        session.openNew()
        session.picked(vault)
        let first = session.keyFileLookup
        session.path = []
        session.openNew()
        session.picked(vault)
        #expect(first?.isCancelled == true)
        gate.release()
        gate.release()
        await first?.value
        await session.keyFileLookup?.value
    }

    @Test("A key file that cannot be bookmarked keeps the one the vault had; the 'not found' notice ends on open")
    func bookmarkFailureAndNotice() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        // The key file's bookmark answers "not found" at once: no real resolution, whose time a loaded CI runner can
        // push past VaultProbe.timeout (#122).
        let database = try UnlockModelTests.database()
        let vaults = VaultsModel(store: sandbox.store, resolver: { _ in .notFound }, service: VaultsModelTests.patientService)
        let session = VaultSession(vaults: vaults, unlock: UnlockModel { _, _ in .success(.inMemory(database)) })
        let vault = try sandbox.file("A.kdbx")
        session.picked(vault)
        session.chooseKeyFile()
        let key = try sandbox.file("a.key", bytes: 32)
        session.picked(key)
        await VaultSessionTests.unlockAndWait(session)
        let missing = URL(filePath: "/nonexistent-\(UUID().uuidString)/x.key")
        let isRemembered = await session.vaults.rememberKeyFile(missing, of: vault)
        #expect(!isRemembered)
        #expect(session.vaults.library.records.first?.keyFileBookmark != nil)

        VaultSessionTests.lockAndLeave(session)
        session.openNew()
        session.picked(try sandbox.file("A.kdbx"))
        await session.keyFileLookup?.value
        #expect(session.unlock.rememberedKeyFileMissing)
        await VaultSessionTests.unlockAndWait(session)
        #expect(!session.unlock.rememberedKeyFileMissing, "opened without it: the notice goes")
    }

    @Test("A remembered key file that lands while the unlock runs is offered if that unlock fails")
    func landsDuringUnlock() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let gate = Gate()
        let openGate = Gate()
        let gated = try await Self.gatedSession(sandbox, gate: gate, opens: false, openGate: openGate)
        let session = gated.session
        session.openNew()
        session.picked(gated.vault)
        session.unlock.unlock()
        #expect(session.unlock.phase == .opening)
        gate.release()
        await session.keyFileLookup?.value
        #expect(session.unlock.keyFileURL == nil, "not applied during the unlock")
        openGate.release()
        await session.unlock.openTask?.value
        #expect(session.unlock.keyFileURL?.lastPathComponent == gated.key.lastPathComponent)
        #expect(session.unlock.phase == .locked, "offered after the failure, which it clears")
    }

    @Test("The model: a key file for another vault is ignored; choosing a key file ends the 'not found' notice")
    func modelGuards() {
        let model = UnlockModel { _, _ in .failure(.wrongPassword) }
        let vault = URL(filePath: "/x/A.kdbx")
        model.choose(vault)
        model.offerRememberedKeyFile(.found(URL(filePath: "/x/b.key")), for: URL(filePath: "/x/B.kdbx"))
        #expect(model.keyFileURL == nil)
        model.offerRememberedKeyFile(.notFound, for: vault)
        #expect(model.rememberedKeyFileMissing)
        model.setKeyFile(URL(filePath: "/x/a.key"))
        #expect(!model.rememberedKeyFileMissing)
    }
}
