// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit
import Testing
@testable import Kadbix

/// LOT-041 part 2 (#40): the presenter of the open vault, and our own coordinated write beside it.
@Suite("Vault presenter", .serialized, .timeLimit(.minutes(2)))
struct VaultPresenterTests {
    /// The presenters this process has registered for `url`, wherever its folder is reached from.
    static func registered(for url: URL) -> Int {
        NSFileCoordinator.filePresenters.filter {
            ($0 as? VaultPresenter)?.presentedItemURL?.lastPathComponent == url.lastPathComponent
        }.count
    }

    /// A file whose name no other test uses.
    static func uniqueFile(_ sandbox: VaultsModelTests.Sandbox) throws -> URL {
        try sandbox.file("\(UUID().uuidString).kdbx")
    }

    @Test("Registered between start and stop, once each, with balanced access")
    func lifecycle() throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let url = try Self.uniqueFile(sandbox)
        let counter = ScopeCounter()
        let presenter = VaultPresenter(url: url, scope: counter.scope()) {}
        #expect(Self.registered(for: url) == 0)
        presenter.start()
        presenter.start()
        #expect(Self.registered(for: url) == 1)
        #expect(counter.started == [url])
        presenter.stop()
        presenter.stop()
        #expect(Self.registered(for: url) == 0)
        #expect(counter.stopped == [url])
    }

    @Test("Another program's coordinated write is heard", arguments: [NSFileCoordinator.WritingOptions(), .forReplacing])
    func hearsOthers(options: NSFileCoordinator.WritingOptions) async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let url = try Self.uniqueFile(sandbox)
        let log = EventLog()
        let presenter = VaultPresenter(url: url) { log.add("changed") }
        presenter.start()
        defer { presenter.stop() }
        var error: NSError?
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: url, options: options, error: &error) { granted in
            try? Data("other".utf8).write(to: granted, options: .atomic)
        }
        #expect(error == nil)
        #expect(await log.wait(for: "changed"))
    }

    @Test("Our own write with the presenter handed over neither waits for it nor tells it")
    func ownWriteIsSilent() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let url = try Self.uniqueFile(sandbox)
        let log = EventLog()
        let presenter = VaultPresenter(url: url) { log.add("changed") }
        presenter.start()
        defer { presenter.stop() }
        // A presenter that cannot answer: a write that asked it would wait for ever.
        presenter.presentedItemOperationQueue.isSuspended = true
        DispatchQueue.global().async {
            let file = CoordinatedVaultFile(url: url, presenter: presenter, exclusion: SaveExclusion())
            file.withExclusiveAccessForTest { try? file.replace(with: Data("ours".utf8)) }
            log.add("written")
        }
        #expect(await log.wait(for: "written"), "the write waited for the app's own presenter")
        presenter.presentedItemOperationQueue.isSuspended = false
        try await Task.sleep(for: .seconds(StorageTests.pause))
        #expect(log.events == ["written"])
    }

    @Test("A vault moved while it is open: the presenter follows it and says so")
    func followsMove() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let url = try Self.uniqueFile(sandbox)
        let moved = sandbox.folder.appending(path: "\(UUID().uuidString)-moved.kdbx")
        let log = EventLog()
        let presenter = VaultPresenter(url: url) { log.add("changed") }
        presenter.start()
        defer { presenter.stop() }
        let coordinator = NSFileCoordinator(filePresenter: nil)
        var error: NSError?
        coordinator.coordinate(
            writingItemAt: url, options: .forMoving, writingItemAt: moved, options: .forReplacing, error: &error
        ) { source, target in
            try? FileManager.default.moveItem(at: source, to: target)
            coordinator.item(at: source, didMoveTo: target)
        }
        var follows = false
        for _ in 0..<500 where !follows {
            follows = presenter.presentedItemURL?.lastPathComponent == moved.lastPathComponent
            if !follows { try await Task.sleep(for: .milliseconds(20)) }
        }
        #expect(follows)
        #expect(await log.wait(for: "changed"))
    }
}
