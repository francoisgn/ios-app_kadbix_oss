// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit
import Testing
@testable import Kadbix

/// #268: reading under file coordination, off the main thread, and stopping when the user gives up.
@MainActor
@Suite("Coordinated read", .timeLimit(.minutes(2)))
struct CoordinatedReadTests {
    private let new = Data("written by the other program".utf8)

    @Test("The read waits for a write under way and gets its bytes; it never blocks the main thread")
    func waitsForWriter() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let url = try sandbox.file("A.kdbx")
        let other = try await OtherWriter(holding: url, thenWriting: new)
        let log = EventLog()
        let reading = Task { @MainActor in
            try await CoordinatedRead.run(url) { granted in
                log.add(Thread.isMainThread ? "main thread" : "read")
                return try? Data(contentsOf: granted)
            }
        }
        // The main actor stays free while the read waits: this sleep comes back.
        try await Task.sleep(for: .seconds(StorageTests.pause))
        #expect(log.events.isEmpty)
        #expect(await other.finish())
        #expect(try await reading.value == new)
        #expect(log.events == ["read"])
    }

    @Test("Cancelled while it waits: the read stops at once, without reading, and gives its access back")
    func cancelledWhileWaiting() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let url = try sandbox.file("A.kdbx")
        let other = try await OtherWriter(holding: url)
        let log = EventLog()
        let counter = ScopeCounter()
        let reading = Task { @MainActor in
            do throws(CoordinatedRead.Failure) {
                try await CoordinatedRead.run(url, scope: counter.scope()) { _ in log.add("read") }
                log.add("returned")
            } catch {
                log.add(error == .cancelled ? "cancelled" : "\(error)")
            }
        }
        try await Task.sleep(for: .seconds(StorageTests.pause))
        reading.cancel()
        // The other writer still holds the file: only the cancellation can end the wait.
        #expect(await log.wait(for: "cancelled"))
        #expect(log.events == ["cancelled"])
        #expect(counter.started == counter.stopped)
        #expect(counter.started == [url])
        #expect(await other.finish())
    }

    @Test("Cancelled before it starts: nothing is read")
    func cancelledBefore() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let url = try sandbox.file("A.kdbx")
        let log = EventLog()
        let reading = Task { @MainActor in
            withUnsafeCurrentTask { $0?.cancel() }
            do throws(CoordinatedRead.Failure) {
                try await CoordinatedRead.run(url) { _ in log.add("read") }
            } catch {
                log.add(error == .cancelled ? "cancelled" : "\(error)")
            }
        }
        await reading.value
        #expect(log.events == ["cancelled"])
    }

    @Test("A coordination error is reported by its cause, the access given back, nothing read")
    func refused() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let url = try sandbox.file("A.kdbx")
        let refusing = RefusingPresenter(url, error: RefusingPresenter.unreachable)
        defer { refusing.remove() }
        let log = EventLog()
        let counter = ScopeCounter()
        await #expect(throws: CoordinatedRead.Failure.access(.unavailable)) {
            try await CoordinatedRead.run(url, scope: counter.scope()) { _ in log.add("read") }
        }
        #expect(log.events.isEmpty)
        #expect(counter.started == [url])
        #expect(counter.stopped == [url])
    }
}
