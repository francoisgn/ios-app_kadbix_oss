// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit
import Testing
#if os(iOS)
import UIKit
#endif
@testable import Kadbix

/// LOT-041 part 3 (review round 1 of #281): saves through a symbolic link and in the background, and what VoiceOver
/// hears. Real files, as `SaveFlowTests`.
@MainActor
@Suite("Save flow, edges", .timeLimit(.minutes(3)))
struct SaveFlowEdgeTests {
    // MARK: Through a symbolic link

    @Test("Opened through a symbolic link: the real file is written, the link stays; one row, one folder of backups")
    func symbolicLink() async throws {
        let flow = try await SaveFlowTests.Flow(link: true)
        let real = flow.url.resolvingSymlinksInPath()
        let original = try Data(contentsOf: real)
        for name in ["Through the link", "Again"] {
            try flow.edit(name)
            #expect(await flow.session.save() == .saved(flow.url))
            let target = try FileManager.default.destinationOfSymbolicLink(atPath: flow.url.path(percentEncoded: false))
            #expect(target.hasSuffix("Near.kdbx"))
            #expect(try await flow.stored(at: real) == name)
        }
        let row = try #require(flow.session.row)
        #expect(flow.session.vaults.library.records.map(\.id) == [row])
        let kept = try VaultBackupFolder.store(for: row, in: flow.backups)
        #expect(try kept.list().map { try kept.contents(of: $0) }.contains(original))
        #expect(try kept.list().count == 2)
        flow.unlock.lock()
        try await flow.reopen()
        #expect(flow.unlock.database?.root.name == "Again")
    }

    // MARK: In the background

    #if os(iOS)
    @Test("The phone locks, then the background time ends while another program holds the file: said on return, or saved by the lock",
          arguments: [true, false])
    func backgroundTimeEnds(lockFirst: Bool) async throws {
        let log = EventLog()
        var expire: (@MainActor @Sendable () -> Void)?
        // The app's own background task, with the system's part played.
        let flow = try await SaveFlowTests.Flow(keepRunning: { expired in
            let task = BackgroundGrace(
                name: "test", expired: expired,
                begin: { _, handler in
                    expire = handler
                    return UIBackgroundTaskIdentifier(rawValue: 1)
                }, end: { _ in log.add("ended") })
            task.begin()
            return { task.end() }
        })
        let original = try Data(contentsOf: flow.url)
        try flow.edit("Mine")
        let other = try await OtherWriter(holding: flow.url)
        let save = Task { await flow.session.save() }
        while !flow.unlock.isSaving { await Task.yield() }
        let timeIsUp = try #require(await Self.value { expire })
        if lockFirst { flow.session.deviceLocked() }
        timeIsUp()
        #expect(log.events == ["ended"], "the system ends an app that keeps its task")
        if !lockFirst { flow.session.deviceLocked() }
        #expect(await save.value == (lockFirst ? .timeUp : .stopped))
        if lockFirst {
            #expect(flow.unlock.saveFailure?.problem == .timeUp)
            #expect(flow.unlock.saveFailure?.lockedMeanwhile == true)
            #expect(await other.finish())
            #expect(try Data(contentsOf: flow.url) == original)
            #expect(log.events == ["ended"])
        } else {
            // The lock found unsaved changes: they get a save of their own (#254), and only that one is spoken of.
            let lockSave = try #require(flow.session.lockSave)
            #expect(await other.finish())
            guard case .saved = await lockSave.value else {
                Issue.record("not saved: \(String(describing: flow.unlock.saveFailure))")
                return
            }
            #expect(flow.unlock.saveFailure == nil)
            #expect(try await flow.stored(at: flow.url) == "Mine")
            #expect(log.events == ["ended", "ended"])
        }
    }
    #endif

    /// `body`'s value once it has one; nil when it does not come.
    static func value<Value>(_ body: () -> Value?) async -> Value? {
        for _ in 0..<10_000 {
            if let value = body() { return value }
            await Task.yield()
        }
        return nil
    }

    @Test("VoiceOver hears that the changes are saved, and only then")
    func announced() async throws {
        let flow = try await SaveFlowTests.Flow()
        let log = EventLog()
        flow.session.announce = { log.add($0) }
        flow.session.startSave()
        try flow.edit("Mine")
        let original = try Data(contentsOf: flow.url)
        try Data("other".utf8).write(to: flow.url, options: .atomic)
        flow.session.startSave()
        for _ in 0..<1_500 where flow.unlock.saveFailure == nil { try await Task.sleep(for: .milliseconds(20)) }
        #expect(flow.unlock.saveFailure != nil)
        #expect(log.events.isEmpty)
        try original.write(to: flow.url, options: .atomic)
        flow.session.startSave()
        #expect(await log.wait(for: String(localized: "Changes saved")))
        #expect(log.events.count == 1)
    }
}
