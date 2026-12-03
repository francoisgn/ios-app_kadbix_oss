// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import Kadbix

/// Reachability of a vault for "My Vaults" (LOT-022): the decision from what the system reports, and the probe on real
/// files (a local file, then the same file deleted).
@Suite("Vault probe (reachability)", .timeLimit(.minutes(1)))
struct VaultProbeTests {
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

        let result = await VaultProbe.check(file.bookmark)
        #expect(result.reachability == .available)
        #expect(result.size == 1234)

        try FileManager.default.removeItem(at: url)
        let gone = await VaultProbe.check(file.bookmark)
        #expect(gone.reachability == .unreachable(.notFound))
    }

    @Test("Garbage bookmark data is not found, never a crash")
    func garbage() async {
        #expect(await VaultProbe.check(Data("not a bookmark".utf8)).reachability == .unreachable(.notFound))
    }

    /// Stands for a file-provider call that blocks and cannot be cancelled.
    static func blockingProviderCall() {
        Thread.sleep(forTimeInterval: 3)
    }

    @Test("A probe blocked in a call that cannot be cancelled still ends as timed out, on time")
    func timeoutBlockingWork() async {
        let clock = ContinuousClock()
        let start = clock.now
        let result = await VaultProbe.withTimeout(.milliseconds(50)) {
            Self.blockingProviderCall()
            return VaultProbe.Result(reachability: .available)
        }
        #expect(result.reachability == .unreachable(.timedOut))
        #expect(clock.now - start < .seconds(1), "answered at the limit, not when the blocked work ended")
    }

    @Test("A probe that does not answer in time ends as timed out")
    func timeout() async {
        let result = await VaultProbe.withTimeout(.milliseconds(50)) {
            try? await Task.sleep(for: .seconds(5))
            return VaultProbe.Result(reachability: .available)
        }
        #expect(result.reachability == .unreachable(.timedOut))
    }
}
