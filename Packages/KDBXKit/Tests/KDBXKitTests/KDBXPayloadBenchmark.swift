// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import KDBXKit

/// Open time after the KDF (header checks, block HMACs, decryption, GZip). Opt-in: `KDBXKIT_BENCHMARK=1 swift test
/// -c release -Xswiftc -enable-testing --filter Benchmark` (docs/PERFORMANCE.md); a debug build measures nothing useful.
@Suite("Benchmark: KDBX 4 payload", .enabled(if: ProcessInfo.processInfo.environment["KDBXKIT_BENCHMARK"] != nil))
struct KDBXPayloadBenchmark {
    static func milliseconds(_ duration: Duration) -> String {
        let seconds = Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
        return String(format: "%.3f ms", seconds * 1000)
    }

    /// Best of 20 runs of the stages after the KDF, and one full open with the KDF for comparison.
    static func measure(_ name: String, data: Data, key: CompositeKey) throws {
        let header = try OuterHeader(bytes: data)
        let keys = try KDBXFile.deriveKeys(header: header, key: key, options: .tests())
        var best = Duration.seconds(1_000)
        for _ in 0..<20 {
            let elapsed = try ContinuousClock().measure {
                _ = try KDBXFile.decryptPayload(from: data, header: header, keys: keys, options: .tests())
            }
            best = min(best, elapsed)
        }
        let full = try ContinuousClock().measure { _ = try KDBXFile.decryptPayload(from: data, key: key, options: .tests()) }
        print("BENCHMARK open \(name) (\(data.count) bytes): \(milliseconds(best)) after KDF (best of 20), \(milliseconds(full)) with KDF")
    }

    @Test("Fixtures", arguments: KDBXFileTests.all)
    func fixtures(fixture: KDBXFileTests.Fixture) throws {
        try Self.measure(fixture.name, data: fixture.data(), key: fixture.key())
    }

    @Test("Synthetic 8 MiB GZip payload in the argon2d-aes fixture's envelope")
    func synthetic() throws {
        var generator = SplitMix64(seed: 8)
        // Text-like data: 16 letters, so it compresses roughly like XML would.
        let payload = (0..<(8 << 20)).map { _ in UInt8(0x61 + generator.next() % 16) }
        let data = try KDBXFileTests.rebuilt(plaintext: GZip.compress(payload))
        try Self.measure("synthetic-8MiB", data: data, key: KDBXFileTests.argon2dAES.key())
    }
}
