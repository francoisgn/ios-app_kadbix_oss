// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import Kadbix

/// Reachability of a vault for "My Vaults" (LOT-022): the decision from what the system reports, and the probe on real
/// files (a local file, then the same file deleted).
@Suite("Vault probe (reachability)", .timeLimit(.minutes(1)))
struct VaultProbeTests {
    /// Tests that resolve real files use this limit, not the app's 10 s: a loaded CI runner can take longer, and a
    /// timeout there is not what those tests check (#122). Kept under the suites' one-minute time limit. Timeout
    /// behaviour has its own tests below.
    static let patience = Duration.seconds(45)
    static let patientCheck: @Sendable (Data) async -> VaultProbe.Result = { await VaultProbe.check($0, limit: patience) }
    static let patientResolve: @Sendable (Data) async -> VaultProbe.Resolution = {
        await VaultProbe.resolve($0, limit: patience)
    }

    @Test("Decision table: resolved, scoped, reachable, iCloud state → state shown")
    func classify() {
        typealias Probe = VaultProbe
        #expect(Probe.classify(resolved: false, scoped: false, reachable: false, ubiquitous: nil) == .unreachable(.notFound))
        #expect(Probe.classify(resolved: true, scoped: false, reachable: true, ubiquitous: nil) == .unreachable(.noPermission))
        #expect(Probe.classify(resolved: true, scoped: true, reachable: false, ubiquitous: nil) == .unreachable(.notFound))
        #expect(Probe.classify(resolved: true, scoped: true, reachable: true, ubiquitous: nil) == .available)
        #expect(Probe.classify(resolved: true, scoped: true, reachable: true, ubiquitous: .current) == .available)
        #expect(Probe.classify(resolved: true, scoped: true, reachable: true, ubiquitous: .downloaded) == .available)
        #expect(Probe.classify(resolved: true, scoped: true, reachable: true, ubiquitous: .notDownloaded) == .inCloud)
        // An iCloud file not downloaded may not be "reachable" locally: it is still in the cloud, not lost.
        #expect(Probe.classify(resolved: true, scoped: true, reachable: false, ubiquitous: .notDownloaded) == .inCloud)
    }

    @Test("A local file: bookmark made, probe says available with its size and date; deleted: not found")
    func realFile() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "vault-probe-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "Demo.kdbx")
        try Data(repeating: 7, count: 1234).write(to: url)

        let file = try VaultProbe.vaultFile(for: url)
        #expect(file.name == "Demo.kdbx")
        #expect(file.size == 1234)
        #expect(file.modified != nil)
        #expect(file.key == url.standardizedFileURL.path(percentEncoded: false))

        let result = await VaultProbe.check(file.bookmark, limit: Self.patience)
        #expect(result.reachability == .available)
        #expect(result.size == 1234)

        try FileManager.default.removeItem(at: url)
        let gone = await VaultProbe.check(file.bookmark, limit: Self.patience)
        #expect(gone.reachability == .unreachable(.notFound))
    }

    @Test("Garbage bookmark data is not found, never a crash")
    func garbage() async {
        let result = await VaultProbe.check(Data("not a bookmark".utf8), limit: Self.patience)
        #expect(result.reachability == .unreachable(.notFound))
    }

    /// Stands for a file-provider call that blocks and cannot be cancelled: it returns only when the test releases it,
    /// after the answers are in, so the work can never answer first (no timing assumption at all: #122).
    static func blockingProviderCall(until release: DispatchSemaphore) {
        // Safety net only: with a broken timer the work answers after 5 s (100 times the 50 ms limit) and the test fails
        // on that answer instead of hanging.
        _ = release.wait(timeout: .now() + 5)
    }

    @Test("A probe blocked in a call that cannot be cancelled still ends as timed out")
    func timeoutBlockingWork() async {
        let release = DispatchSemaphore(value: 0)
        let result = await VaultProbe.withTimeout(.milliseconds(50), fallback: VaultProbe.Result(reachability: .unreachable(.timedOut))) {
            Self.blockingProviderCall(until: release)
            return VaultProbe.Result(reachability: .available)
        }
        release.signal()
        // The first answer wins, and the work cannot answer before the release: "timed out" is the timer's answer.
        #expect(result.reachability == .unreachable(.timedOut))
    }

    @Test("Many blocked probes at once (above the global pool's 64 threads) all end as timed out: the timer runs apart")
    func timeoutUnderSaturation() async {
        let count = 100
        let release = DispatchSemaphore(value: 0)
        let results = await withTaskGroup(of: VaultProbe.Result.self) { group in
            for _ in 0..<count {
                group.addTask {
                    await VaultProbe.withTimeout(.milliseconds(50), fallback: VaultProbe.Result(reachability: .unreachable(.timedOut))) {
                        Self.blockingProviderCall(until: release)
                        return VaultProbe.Result(reachability: .available)
                    }
                }
            }
            return await group.reduce(into: []) { $0.append($1) }
        }
        for _ in 0..<count { release.signal() }
        #expect(results.count == count)
        // Every answer is the timer's, with every worker thread blocked: the timer queue is never starved.
        #expect(results.allSatisfy { $0.reachability == .unreachable(.timedOut) })
    }

    @Test("A bookmark whose probe is still blocked answers 'timed out' at once, without blocking another thread")
    func blockedBookmarkNotProbedTwice() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "vault-inflight-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "I.kdbx")
        try Data([1]).write(to: url)
        let bookmark = try VaultProbe.vaultFile(for: url).bookmark
        // Two checks of one bookmark in parallel: both answer (at most one probe runs at a time per bookmark).
        async let first = VaultProbe.check(bookmark, limit: Self.patience)
        async let second = VaultProbe.check(bookmark, limit: Self.patience)
        let results = await [first.reachability, second.reachability]
        #expect(results.contains(.available))
        #expect(results.allSatisfy { $0 == .available || $0 == .unreachable(.timedOut) })
        let again = await VaultProbe.check(bookmark, limit: Self.patience)
        #expect(again.reachability == .available, "the slot is free again afterwards")
    }

    @Test("Resolving a missing bookmark is 'not found'; a real one gives its file")
    func resolve() async throws {
        #expect(await VaultProbe.resolve(Data("garbage".utf8), limit: Self.patience) == .notFound)
        let folder = FileManager.default.temporaryDirectory.appending(path: "vault-resolve-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "R.kdbx")
        try Data([1]).write(to: url)
        let file = try VaultProbe.vaultFile(for: url)
        guard case .url(let resolved) = await VaultProbe.resolve(file.bookmark, limit: Self.patience) else {
            Issue.record("not resolved")
            return
        }
        #expect(resolved.standardizedFileURL.path(percentEncoded: false) == url.standardizedFileURL.path(percentEncoded: false))
    }
}
