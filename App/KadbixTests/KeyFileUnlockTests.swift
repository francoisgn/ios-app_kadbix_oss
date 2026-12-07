// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit
import Testing
@testable import Kadbix

/// LOT-023 part 2 (#32): unlocking with a key file, the empty-password ambiguity, key-file errors, and the key file
/// remembered per vault (its location only).
@MainActor
@Suite("Key file unlock", .timeLimit(.minutes(1)))
struct KeyFileUnlockTests {
    static let vault = "pykeepass/kdbx40-argon2d-chacha20-keyfile.kdbx"
    static let keyFile = "pykeepass/kdbx40-argon2d-chacha20-keyfile.key"

    static func keyFileURL() -> URL {
        DatabaseOpenerTests.fixtures.appending(path: keyFile)
    }

    @Test("Password and key file open the pykeepass key-file vault; the password alone is a wrong key")
    func opensWithKeyFile() throws {
        let data = try DatabaseOpenerTests.fixture(Self.vault)
        let key = try KeyFile(contentsOf: Self.keyFileURL())
        let outline = try DatabaseOpener.open(
            data, password: DatabaseOpenerTests.password(), keyFile: key, options: DatabaseOpener.options())
        #expect(!outline.name.isEmpty)
        #expect(throws: DatabaseOpenError.wrongPassword) {
            try DatabaseOpener.open(data, password: DatabaseOpenerTests.password(), options: DatabaseOpener.options())
        }
        #expect(throws: DatabaseOpenError.wrongPassword) {
            try DatabaseOpener.open(data, password: "", keyFile: key, options: DatabaseOpener.options())
        }
    }

    @Test("A key-file-only vault (KeePassXC 2.7.10, no password) opens with an empty password field and its key file")
    func keyFileOnly() throws {
        let data = try DatabaseOpenerTests.fixture("keepassxc-2.7.10/kdbx-keyfile-only.kdbx")
        let key = try KeyFile(contentsOf: DatabaseOpenerTests.fixtures.appending(path: "keepassxc-2.7.10/kdbx-keyfile-only.keyx"))
        let outline = try DatabaseOpener.open(data, password: "", keyFile: key, options: DatabaseOpener.options())
        // keepassxc-cli db-info: 1 group (the root), 0 entries (MANIFEST.md).
        #expect(outline.groups.isEmpty)
        #expect(outline.entries.isEmpty)
        #expect(throws: DatabaseOpenError.wrongPassword) {
            try DatabaseOpener.open(data, password: "x", keyFile: key, options: DatabaseOpener.options())
        }
    }

    @Test("A vault with an EMPTY password and a key file (KeePassXC 2.7.10) opens with an empty field: second attempt")
    func emptyPasswordAndKeyFile() throws {
        let data = try DatabaseOpenerTests.fixture("keepassxc-2.7.10/kdbx-keyfile-emptypw.kdbx")
        let key = try KeyFile(contentsOf: DatabaseOpenerTests.fixtures.appending(path: "keepassxc-2.7.10/kdbx-keyfile-emptypw.keyx"))
        let outline = try DatabaseOpener.open(data, password: "", keyFile: key, options: DatabaseOpener.options())
        // keepassxc-cli db-info: 1 group (the root), 0 entries (MANIFEST.md).
        #expect(outline.groups.isEmpty && outline.entries.isEmpty)
    }

    @Test("A cancelled key-file picker does not turn the next vault pick into a key file")
    func cancelledKeyFilePicker() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let session = try VaultSessionTests.session(sandbox)
        let first = try sandbox.file("A.kdbx")
        session.picked(first)
        session.chooseKeyFile()
        session.isImporting = false  // cancelled
        session.path = []
        session.openNew()
        let second = try sandbox.file("B.kdbx")
        session.picked(second)
        #expect(session.unlock.fileURL == second)
        #expect(session.unlock.keyFileURL == nil)
    }

    @Test("The key file cannot change while an unlock is in progress")
    func noChangeWhileOpening() throws {
        let model = UnlockModel { _, _ in
            try? await Task.sleep(for: .seconds(30))
            return .failure(.cancelled)
        }
        model.choose(UnlockModelTests.file)
        model.unlock()
        model.setKeyFile(Self.keyFileURL())
        #expect(model.keyFileURL == nil)
        model.lock()
    }

    @Test("Open Vault on a listed file, and Locate…, offer that row's key file; one that no longer resolves is said")
    func pickedOffersKeyFile() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let session = try VaultSessionTests.session(sandbox)
        let vault = try sandbox.file("A.kdbx")
        let keyURL = try sandbox.file("a.key", bytes: 32)
        session.picked(vault)
        session.chooseKeyFile()
        session.picked(keyURL)
        await VaultSessionTests.unlockAndWait(session)
        session.path = []
        // Open Vault, same file again.
        session.openNew()
        session.picked(vault)
        await session.keyFileLookup?.value
        #expect(session.unlock.keyFileURL?.lastPathComponent == "a.key")
        // Locate… the row onto a moved copy.
        session.path = []
        let record = try #require(session.vaults.library.records.first)
        session.locate(record)
        session.picked(try sandbox.file("Moved.kdbx"))
        await session.keyFileLookup?.value
        #expect(session.unlock.keyFileURL?.lastPathComponent == "a.key")
        // The key file is gone: reopening the row's file says so ("Locate…" repoints the row only once it opens).
        session.path = []
        try FileManager.default.removeItem(at: keyURL)
        session.openNew()
        session.picked(vault)
        await session.keyFileLookup?.value
        #expect(session.unlock.keyFileURL == nil)
        #expect(session.unlock.rememberedKeyFileMissing)
    }

    @Test("An empty field with a key file tries no password, then the empty one; otherwise exactly what was typed")
    func attempts() {
        #expect(DatabaseOpener.passwordAttempts(typed: "", hasKeyFile: true) == [nil, ""])
        #expect(DatabaseOpener.passwordAttempts(typed: "", hasKeyFile: false) == [""])
        #expect(DatabaseOpener.passwordAttempts(typed: "pw", hasKeyFile: true) == ["pw"])
        #expect(DatabaseOpener.passwordAttempts(typed: "pw", hasKeyFile: false) == ["pw"])
    }

    @Test("The default opener reads the key file it is given; a missing or empty key file has its own message")
    func defaultOpener() async throws {
        let url = DatabaseOpenerTests.fixtures.appending(path: Self.vault)
        let password = try DatabaseOpenerTests.password()
        let opened = await UnlockModel.openFile(url, credentials: .init(password: password, keyFile: Self.keyFileURL()))
        #expect((try? opened.get()) != nil)
        let missing = await UnlockModel.openFile(
            url, credentials: .init(password: password, keyFile: Self.keyFileURL().appending(path: "missing")))
        #expect(missing == .failure(.keyFileUnreadable))
        let folder = FileManager.default.temporaryDirectory.appending(path: "keyfile-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let empty = folder.appending(path: "empty.key")
        try Data().write(to: empty)
        let invalid = await UnlockModel.openFile(url, credentials: .init(password: password, keyFile: empty))
        #expect(invalid == .failure(.keyFileInvalid))
    }

    @Test("The model hands the chosen key file to the opener, keeps it across a lock, and a new choice clears a failure")
    func modelCarriesKeyFile() async throws {
        let outline = try UnlockModelTests.outline()
        let seen = UnlockModelTests.Probe()
        let keys = KeyProbe()
        let model = UnlockModel { _, credentials in
            seen.record(credentials.password)
            keys.record(credentials.keyFile)
            return credentials.keyFile == nil ? .failure(.wrongPassword) : .success(outline)
        }
        model.choose(UnlockModelTests.file)
        model.unlock()
        await model.openTask?.value
        #expect(model.phase == .failed(.wrongPassword))
        model.setKeyFile(Self.keyFileURL())
        #expect(model.phase == .locked, "a new key file clears the failure")
        model.unlock()
        await model.openTask?.value
        #expect(model.phase == .opened(outline))
        #expect(keys.urls == [nil, Self.keyFileURL()])
        model.lock()
        #expect(model.keyFileURL == Self.keyFileURL(), "a lock keeps the key file's location")
        model.choose(UnlockModelTests.file)
        #expect(model.keyFileURL == nil, "another vault starts without it")
        let credentials = UnlockModel.Credentials(password: "secret-typed", keyFile: nil)
        var dumped = ""
        dump(credentials, to: &dumped)
        for text in ["\(credentials)", String(reflecting: credentials), dumped] {
            #expect(!text.contains("secret-typed"), "\(text)")
        }
    }

    final class KeyProbe: @unchecked Sendable {
        private let lock = NSLock()
        private var _urls: [URL?] = []
        var urls: [URL?] { lock.withLock { _urls } }
        func record(_ url: URL?) { lock.withLock { _urls.append(url) } }
    }

    @Test("The session: key file picked on the unlock screen, remembered for the row once it opens, offered again")
    func sessionRemembersKeyFile() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let session = try VaultSessionTests.session(sandbox)
        let keyURL = try sandbox.file("vault.key", bytes: 32)
        session.picked(try sandbox.file("A.kdbx"))
        session.chooseKeyFile()
        #expect(session.importTarget == .keyFile)
        session.picked(keyURL)
        #expect(session.unlock.keyFileURL == keyURL)
        #expect(session.importTarget == .vault)
        #expect(session.path == [.vault], "picking a key file does not change the vault")
        await VaultSessionTests.unlockAndWait(session)
        let record = try #require(session.vaults.library.records.first)
        #expect(record.keyFileBookmark != nil)
        session.path = []
        await session.open(record)
        await session.keyFileLookup?.value
        #expect(session.unlock.keyFileURL?.standardizedFileURL.path(percentEncoded: false)
            == keyURL.standardizedFileURL.path(percentEncoded: false))
        session.unlock.setKeyFile(nil)
        await VaultSessionTests.unlockAndWait(session)
        #expect(session.vaults.library.records.first?.keyFileBookmark == nil, "opened without it: forgotten")
    }

    @Test("Persistence: the key-file bookmark round-trips; a document from before part 2 reads with none")
    func persistence() throws {
        var library = VaultLibraryTests.library()
        let id = try #require(library.records.first?.id)
        library.setKeyFile(Data([1, 2, 3]), for: id)
        let decoded = try VaultLibraryStore.decode(VaultLibraryStore.encode(library))
        #expect(decoded.records.first { $0.id == id }?.keyFileBookmark == Data([1, 2, 3]))
        let old = try VaultLibraryStore.decode(VaultLibraryStore.encode(VaultLibraryTests.library()))
        #expect(old.records.allSatisfy { $0.keyFileBookmark == nil })
    }

    /// Holds each key-file resolution until the test releases it, one at a time.
    final class Gate: @unchecked Sendable {
        private let lock = NSLock()
        private var waiting: [CheckedContinuation<Void, Never>] = []
        private var released = 0

        func wait() async {
            await withCheckedContinuation { continuation in
                let go = lock.withLock { () -> Bool in
                    if released > 0 { released -= 1; return true }
                    waiting.append(continuation)
                    return false
                }
                if go { continuation.resume() }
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
    static func gatedSession(
        _ sandbox: VaultsModelTests.Sandbox, gate: Gate, opens: Bool = true,
        answer: VaultProbe.Resolution? = nil
    ) async throws -> (VaultSession, vault: URL, key: URL) {
        let outline = try UnlockModelTests.outline()
        let vaults = VaultsModel(store: sandbox.store, resolver: { bookmark in
            await gate.wait()
            if let answer { return answer }
            return await VaultProbe.resolve(bookmark)
        })
        let session = VaultSession(vaults: vaults, unlock: UnlockModel { _, credentials in
            opens || credentials.keyFile != nil ? .success(outline) : .failure(.wrongPassword)
        })
        let vault = try sandbox.file("A.kdbx")
        let key = try sandbox.file("a.key", bytes: 32)
        session.picked(vault)
        session.chooseKeyFile()
        session.picked(key)
        await VaultSessionTests.unlockAndWait(session)
        session.path = []
        return (session, vault, key)
    }

    @Test("A key file chosen, or removed, while the remembered one resolves is kept: the late one never overrides it")
    func userChoiceWins() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let gate = Gate()
        let (session, vault, _) = try await Self.gatedSession(sandbox, gate: gate)
        let other = try sandbox.file("other.key", bytes: 32)
        session.openNew()
        session.picked(vault)
        session.unlock.setKeyFile(other)
        gate.release()
        await session.keyFileLookup?.value
        #expect(session.unlock.keyFileURL == other)

        session.path = []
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
        let (session, vault, key) = try await Self.gatedSession(sandbox, gate: gate, opens: false)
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
        let (session, vault, _) = try await Self.gatedSession(sandbox, gate: gate)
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
        let (session, vault, _) = try await Self.gatedSession(sandbox, gate: gate, answer: .timedOut)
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
        let session = try VaultSessionTests.session(sandbox)
        session.picked(try sandbox.file("A.kdbx"))
        session.chooseKeyFile()
        let key = try sandbox.file("a.key", bytes: 32)
        session.picked(key)
        await VaultSessionTests.unlockAndWait(session)
        let id = try #require(session.vaults.library.records.first?.id)
        session.vaults.rememberKeyFile(URL(filePath: "/nonexistent-\(UUID().uuidString)/x.key"), for: id)
        #expect(session.vaults.library.records.first?.keyFileBookmark != nil)

        session.path = []
        try FileManager.default.removeItem(at: key)
        session.openNew()
        session.picked(try sandbox.file("A.kdbx"))
        await session.keyFileLookup?.value
        #expect(session.unlock.rememberedKeyFileMissing)
        await VaultSessionTests.unlockAndWait(session)
        #expect(!session.unlock.rememberedKeyFileMissing, "opened without it: the notice goes")
    }
}
