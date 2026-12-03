// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import Kadbix

/// The "My Vaults" screen model: every change is saved at once, a successful open joins or refreshes the list, a check
/// shows the file's state and refreshes its date and size.
@MainActor
@Suite("My Vaults model", .timeLimit(.minutes(1)))
struct VaultsModelTests {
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

    @Test("A successful open records the vault and saves the list")
    func recordOpened() throws {
        let sandbox = try Sandbox()
        let model = VaultsModel(store: sandbox.store)
        let url = try sandbox.file("Home.kdbx")
        try model.recordOpened(url)
        #expect(model.library.records.map(\.name) == ["Home.kdbx"])
        #expect(model.library.records.first?.lastOpened != nil)
        #expect(sandbox.store.load() == model.library)
        try model.recordOpened(url)
        #expect(model.library.records.count == 1)
    }

    @Test("Pin, hide, remove and sort are saved as soon as they change")
    func changesSaved() throws {
        let sandbox = try Sandbox()
        let model = VaultsModel(store: sandbox.store)
        try model.recordOpened(sandbox.file("A.kdbx"))
        try model.recordOpened(sandbox.file("B.kdbx"))
        let a = try #require(model.library.records.first { $0.name == "A.kdbx" }).id
        let b = try #require(model.library.records.first { $0.name == "B.kdbx" }).id
        model.pin(a)
        #expect(sandbox.store.load().pinned.map(\.id) == [a])
        model.setSort(.size)
        #expect(sandbox.store.load().sort == .size)
        model.setHidden(true, b)
        #expect(sandbox.store.load().records.first { $0.id == b }?.isHidden == true)
        model.remove(b)
        #expect(sandbox.store.load().records.map(\.id) == [a])
        #expect(VaultsModel(store: sandbox.store).library == model.library, "a new model reads what was saved")
    }

    @Test("Check: available with a check mark state, then not found once the file is deleted")
    func check() async throws {
        let sandbox = try Sandbox()
        let model = VaultsModel(store: sandbox.store)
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
    func resolve() throws {
        let sandbox = try Sandbox()
        let model = VaultsModel(store: sandbox.store)
        let url = try sandbox.file("Open.kdbx")
        try model.recordOpened(url)
        let record = try #require(model.library.records.first)
        #expect(model.url(for: record)?.standardizedFileURL.path(percentEncoded: false)
            == url.standardizedFileURL.path(percentEncoded: false))
    }
}
