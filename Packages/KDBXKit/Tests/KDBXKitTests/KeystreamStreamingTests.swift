// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import KDBXKit

/// The streaming contract both ciphers share: KDBX's inner stream encrypts protected values one after another with
/// one cipher instance whose state is never reset (docs/specs/README.md §1.2 "Inner encryption"), so cutting a
/// message anywhere across several `xor` calls must give exactly the output of one call.
@Suite("Keystream streaming")
struct KeystreamStreamingTests {
    enum Algorithm: String, CaseIterable, Sendable {
        case chaCha20, salsa20

        func make() throws(CryptoError) -> any KeystreamCipher {
            switch self {
            case .chaCha20:
                try ChaCha20(key: [UInt8](0...31), nonce: [UInt8](repeating: 0x4A, count: 12), counter: 1)
            case .salsa20:
                try Salsa20(key: [UInt8](0...31), nonce: [UInt8](1...8))
            }
        }
    }

    /// Chunk patterns: empty chunks, single bytes, block-sized and block-crossing chunks, one long tail.
    static let splits: [[Int]] = [
        [0, 1, 63, 0, 64, 65, 1, 127, 128, 1],
        [1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1],
        [64, 64, 64, 64, 64, 64, 64, 64],
        [7, 200, 3, 333, 31],
        [600]
    ]

    @Test("Several xor calls at arbitrary offsets equal one call",
          arguments: Algorithm.allCases, splits)
    func splitEqualsWhole(algorithm: Algorithm, split: [Int]) throws {
        let message = (0..<600).map { UInt8(truncatingIfNeeded: $0 &* 37 &+ 11) }
        var whole = message
        try algorithm.make().xor(&whole)

        let cipher = try algorithm.make()
        var pieces: [UInt8] = []
        var start = 0
        for length in split + [message.count] {
            let end = min(start + length, message.count)
            var chunk = Array(message[start..<end])
            try cipher.xor(&chunk)
            pieces += chunk
            start = end
        }
        #expect(pieces == whole)
    }

    /// Random cut points (seeded, so a failure reproduces), many lengths around the 64-byte block size.
    @Test("Random splits equal one call", arguments: Algorithm.allCases)
    func randomSplits(algorithm: Algorithm) throws {
        var generator = SplitMix64(seed: 0x4B44_4258_0004)
        for _ in 0..<50 {
            let length = Int.random(in: 0...1_000, using: &generator)
            let message = (0..<length).map { _ in UInt8.random(in: 0...255, using: &generator) }
            var whole = message
            try algorithm.make().xor(&whole)
            let cipher = try algorithm.make()
            var pieces: [UInt8] = []
            var start = 0
            while start < length {
                let end = min(length, start + Int.random(in: 0...150, using: &generator))
                var chunk = Array(message[start..<end])
                try cipher.xor(&chunk)
                pieces += chunk
                start = end
            }
            #expect(pieces == whole)
        }
    }

    /// `xor` consumes exactly the bytes it is given: the second call continues where the first stopped.
    @Test("Each call consumes exactly its length", arguments: Algorithm.allCases)
    func consumesExactly(algorithm: Algorithm) throws {
        let full = try keystream(algorithm.make(), count: 200)
        let cipher = try algorithm.make()
        #expect(try keystream(cipher, count: 5) == Array(full[0..<5]))
        #expect(try keystream(cipher, count: 0).isEmpty)
        #expect(try keystream(cipher, count: 70) == Array(full[5..<75]))
        #expect(try keystream(cipher, count: 125) == Array(full[75..<200]))
    }
}

/// KDBX inner random stream set-up (docs/specs/README.md §1.2 "Inner encryption", from
/// https://keepass.info/help/kb/kdbx.html): the inner key K from the inner header (ID 2) becomes the cipher's key and
/// nonce. No official vector exists; these tests pin the derivation to its definition. Checked end to end against
/// KeePass-made files when LOT-009 decrypts protected values.
@Suite("KDBX inner stream set-up")
struct InnerStreamSetupTests {
    private typealias Backend = PlatformCrypto

    static let innerKey = [UInt8](0..<64)

    /// ChaCha20 (inner stream ID 3): H = SHA-512(K), key = H[0..<32], nonce = H[32..<44].
    @Test("ChaCha20 inner stream: key and nonce from SHA-512(K)")
    func chaCha20() throws {
        let hash = Backend.sha512(Self.innerKey)
        let expected = try keystream(
            ChaCha20(key: Array(hash[0..<32]), nonce: Array(hash[32..<44]), counter: 0), count: 300)
        #expect(try keystream(Backend.innerStreamChaCha20(key: Self.innerKey), count: 300) == expected)
    }

    /// Salsa20 (inner stream ID 2): key = SHA-256(K), the fixed nonce of kdbx.html (read from the vector file, so
    /// the code's constant is checked against an independent copy), stream from block 0.
    @Test("Salsa20 inner stream: key SHA-256(K), fixed nonce")
    func salsa20() throws {
        let vector = TestVectors.load("chacha20-salsa20").first { $0.string("group") == "kdbx-inner-salsa20-nonce" }
        let nonce = try #require(vector).hex("nonce")
        try #require(nonce.count == 8)
        let expected = try keystream(Salsa20(key: Backend.sha256(Self.innerKey), nonce: nonce), count: 300)
        #expect(try keystream(Backend.innerStreamSalsa20(key: Self.innerKey), count: 300) == expected)
    }

    /// kdbx.html says K "should" be 64 bytes for ChaCha20 and sets no length for Salsa20 (KeePass 3.1 files use 32):
    /// both hash K first, so any length is read.
    @Test("Any inner key length is accepted", arguments: [0, 1, 32, 64, 100])
    func anyKeyLength(length: Int) throws {
        let key = [UInt8](repeating: 0x5A, count: length)
        #expect(try keystream(Backend.innerStreamChaCha20(key: key), count: 1).count == 1)
        #expect(try keystream(Backend.innerStreamSalsa20(key: key), count: 1).count == 1)
    }
}

/// Throughput of the two keystreams over 1 MiB. Opt-in: `KDBXKIT_BENCHMARK=1 swift test -c release
/// -Xswiftc -enable-testing --filter Benchmark` (docs/PERFORMANCE.md); a debug build measures nothing useful.
@Suite("Benchmark: keystreams", .enabled(if: ProcessInfo.processInfo.environment["KDBXKIT_BENCHMARK"] != nil))
struct KeystreamBenchmark {
    @Test("MB/s over 1 MiB", arguments: KeystreamStreamingTests.Algorithm.allCases)
    func throughput(algorithm: KeystreamStreamingTests.Algorithm) throws {
        let size = 1 << 20
        var best = Duration.seconds(1_000)
        for _ in 0..<10 {
            var data = [UInt8](repeating: 0, count: size)
            let cipher = try algorithm.make()
            let elapsed = try ContinuousClock().measure { try cipher.xor(&data) }
            best = min(best, elapsed)
        }
        let seconds = Double(best.components.seconds) + Double(best.components.attoseconds) / 1e18
        let megabytesPerSecond = Double(size) / 1_000_000 / seconds
        print("BENCHMARK \(algorithm.rawValue): \(String(format: "%.1f", megabytesPerSecond)) MB/s (1 MiB, best of 10)")
        #expect(megabytesPerSecond > 0)
    }
}

/// SplitMix64 (Steele, Lea, Flood, OOPSLA 2014): a tiny seeded generator so random tests reproduce.
struct SplitMix64: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }
}
