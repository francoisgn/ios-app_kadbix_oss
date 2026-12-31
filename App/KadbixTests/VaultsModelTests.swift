// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import Kadbix

/// The "My Vaults" screen model: every change is saved at once, a successful open joins or refreshes the list, a check
/// shows the file's state and refreshes its date and size.
@MainActor
@Suite("My Vaults model", .timeLimit(.minutes(1)))
struct VaultsModelTests {
    /// A model whose probe and resolver wait as long as a loaded machine needs (#122).
    static func patient(_ store: VaultLibraryStore, biometricStore: any BiometricStore = KeychainBiometricStore()) -> VaultsModel {
        VaultsModel(
            store: store, probe: VaultProbeTests.patientCheck, resolver: VaultProbeTests.patientResolve,
            biometricStore: biometricStore, service: patientService)
    }

    /// Real answers, with the tests' own limit (`VaultProbeTests.patience`).
    static let patientService = VaultsModel.StorageService(limit: VaultProbeTests.patience)

    /// A temporary store folder and a real vault-like file in it.
    final class Sandbox {
        let folder = FileManager.default.temporaryDirectory.appending(path: "vaults-model-\(UUID().uuidString)")
        var store: VaultLibraryStore { VaultLibraryStore(folder: folder.appending(path: "store")) }

        init() throws {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }

        func file(_ name: String, bytes: Int = 100) throws -> URL {
            let url = folder.appending(path: name)
            try Data(repeating: 1, count: bytes).write(to: url)
            return url
        }

        deinit { try? FileManager.default.removeItem(at: folder) }
    }

    @Test("While the saved list cannot be read, changes are not saved over it; it is merged once it reads again")
    func unreadableNotOverwritten() throws {
        let sandbox = try Sandbox()
        let first = VaultsModelTests.patient(sandbox.store)
        first.pin(try first.recordOpened(sandbox.file("Kept.kdbx")))
        let path = sandbox.store.file.path(percentEncoded: false)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: path)
        let blocked = VaultsModelTests.patient(sandbox.store)
        #expect(!blocked.canSave)
        try blocked.recordOpened(sandbox.file("New.kdbx"))
        try blocked.recordOpened(sandbox.file("Kept.kdbx"))
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: path)
        #expect(sandbox.store.saved?.records.map(\.name) == ["Kept.kdbx"], "nothing written while unreadable")
        blocked.setSort(.name)
        #expect(blocked.canSave)
        #expect(Set(sandbox.store.saved?.records.map(\.name) ?? []) == ["Kept.kdbx", "New.kdbx"])
        // A vault pinned in the saved list and reopened while it was unreadable keeps its row and its pin.
        let kept = try #require(sandbox.store.saved?.records.first { $0.name == "Kept.kdbx" })
        #expect(kept.pinOrder != nil)
    }

    @Test("A check stores what the probe learnt, the refreshed bookmark included; a vault removed meanwhile stays removed")
    func checkStoresProbeResult() async throws {
        let sandbox = try Sandbox()
        let refreshed = Data("fresh".utf8)
        let model = VaultsModel(store: sandbox.store) { _ in
            VaultProbe.Result(reachability: .inCloud, modified: nil, size: 77, refreshedBookmark: refreshed)
        }
        try model.recordOpened(sandbox.file("A.kdbx"))
        let id = try #require(model.library.records.first).id
        await model.check(id)
        #expect(model.reachability[id] == .inCloud)
        #expect(model.library.records.first?.bookmark == refreshed)
        #expect(sandbox.store.saved?.records.first?.bookmark == refreshed)
        #expect(model.library.records.first?.fileSize == 77)

        let (started, startedContinuation) = AsyncStream<Void>.makeStream()
        let (gate, gateContinuation) = AsyncStream<Void>.makeStream()
        let slow = VaultsModel(store: VaultLibraryStore(folder: sandbox.folder.appending(path: "slow"))) { _ in
            startedContinuation.yield()
            for await _ in gate { break }
            return VaultProbe.Result(reachability: .available)
        }
        try slow.recordOpened(sandbox.file("B.kdbx"))
        let vaultB = try #require(slow.library.records.first).id
        let task = Task { await slow.check(vaultB) }
        for await _ in started { break }
        slow.remove(vaultB)
        gateContinuation.yield()
        await task.value
        #expect(slow.reachability[vaultB] == nil)
        #expect(slow.library.records.isEmpty)
    }

    @Test("A check that ends after Locate re-pointed the row does not apply the old file's result")
    func checkAfterRepoint() async throws {
        let sandbox = try Sandbox()
        let (started, startedContinuation) = AsyncStream<Void>.makeStream()
        let (gate, gateContinuation) = AsyncStream<Void>.makeStream()
        let model = VaultsModel(store: sandbox.store) { _ in
            startedContinuation.yield()
            for await _ in gate { break }
            return VaultProbe.Result(reachability: .unreachable(.notFound), refreshedBookmark: Data("old".utf8))
        }
        let id = try model.recordOpened(sandbox.file("Old.kdbx"))
        let task = Task { await model.check(id) }
        for await _ in started { break }
        try model.recordOpened(sandbox.file("New.kdbx"), row: id)
        let bookmark = model.library.records.first?.bookmark
        gateContinuation.yield()
        await task.value
        #expect(model.reachability[id] == .available, "the re-pointed row keeps the state of its new file")
        #expect(model.library.records.first?.bookmark == bookmark)
    }

    @Test("A successful open records the vault and saves the list")
    func recordOpened() throws {
        let sandbox = try Sandbox()
        let model = VaultsModelTests.patient(sandbox.store)
        let url = try sandbox.file("Home.kdbx")
        try model.recordOpened(url)
        #expect(model.library.records.map(\.name) == ["Home.kdbx"])
        #expect(model.library.records.first?.lastOpened != nil)
        #expect(sandbox.store.saved == model.library)
        try model.recordOpened(url)
        #expect(model.library.records.count == 1)
    }

    @Test("Pin, hide, remove and sort are saved as soon as they change")
    func changesSaved() throws {
        let sandbox = try Sandbox()
        let model = VaultsModelTests.patient(sandbox.store)
        try model.recordOpened(sandbox.file("A.kdbx"))
        try model.recordOpened(sandbox.file("B.kdbx"))
        let vaultA = try #require(model.library.records.first { $0.name == "A.kdbx" }).id
        let vaultB = try #require(model.library.records.first { $0.name == "B.kdbx" }).id
        model.pin(vaultA)
        #expect(sandbox.store.saved?.pinned.map(\.id) == [vaultA])
        model.setSort(.size)
        #expect(sandbox.store.saved?.sort == .size)
        model.setHidden(true, vaultB)
        #expect(sandbox.store.saved?.records.first { $0.id == vaultB }?.isHidden == true)
        model.remove(vaultB)
        #expect(sandbox.store.saved?.records.map(\.id) == [vaultA])
        #expect(VaultsModelTests.patient(sandbox.store).library == model.library, "a new model reads what was saved")
    }

    @Test("Check: available with a check mark state, then not found once the file is deleted")
    func check() async throws {
        let sandbox = try Sandbox()
        let model = VaultsModelTests.patient(sandbox.store)
        let url = try sandbox.file("Work.kdbx", bytes: 300)
        try model.recordOpened(url)
        let id = try #require(model.library.records.first).id
        #expect(model.reachability[id] == .available, "a vault that just opened is available")
        await model.check(id)
        #expect(model.reachability[id] == .available)
        #expect(model.library.records.first?.fileSize == 300)
        try FileManager.default.removeItem(at: url)
        await model.checkAll()
        #expect(model.reachability[id] == .unreachable(.notFound))
    }

    @Test("Resolving a vault for unlocking gives its file URL")
    func resolve() async throws {
        let sandbox = try Sandbox()
        let model = VaultsModelTests.patient(sandbox.store)
        let url = try sandbox.file("Open.kdbx")
        try model.recordOpened(url)
        let record = try #require(model.library.records.first)
        guard case .url(let resolved) = await model.resolve(record) else { Issue.record("not resolved"); return }
        #expect(resolved.standardizedFileURL.path(percentEncoded: false)
            == url.standardizedFileURL.path(percentEncoded: false))
    }
}

extension VaultLibraryStore {
    /// The saved list, or nil when the file cannot be read.
    var saved: VaultLibrary? {
        if case .library(let library) = load() { library } else { nil }
    }
}

extension VaultsModel {
    /// Lists a file at once: how a test sets up a list. The app asks off the main actor (`list`, #399).
    @discardableResult
    func recordOpened(_ url: URL, at date: Date = .now, row: VaultRecord.ID? = nil) throws -> VaultRecord.ID {
        record(try VaultProbe.vaultFile(for: url), at: date, row: row)
    }
}
