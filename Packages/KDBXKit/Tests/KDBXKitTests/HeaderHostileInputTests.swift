// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import KDBXKit

/// Parsers are total (AGENTS.md §3.6): any input yields a value or a thrown error, never a trap.
@Suite("Header parsers on hostile input")
struct HeaderHostileInputTests {
    /// Deterministic generator (SplitMix64) so that a failure is reproducible from the printed iteration.
    struct SplitMix64: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var value = state
            value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
            value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
            return value ^ (value >> 31)
        }
    }

    static func samples() throws -> [[UInt8]] {
        [
            OuterHeaderTests.kdbx4(fields: OuterHeaderTests.kdbx4Fields(extra: OuterHeaderTests.field4(12, OuterHeaderTests.customData))),
            Array(try OuterHeaderFixtureTests.fixture("keepassxc-2.7.6/password")),
            Array(try OuterHeaderFixtureTests.fixture("pykeepass/kdbx40-argon2d-aes"))
        ]
    }

    @Test("Every truncation inside the header throws")
    func truncations() throws {
        for sample in try Self.samples() {
            let end = try OuterHeader(bytes: sample).byteRange.upperBound
            for length in 0..<end {
                #expect(throws: OuterHeaderError.self) { try OuterHeader(bytes: sample.prefix(length)) }
            }
        }
    }

    @Test("Random bytes after a valid preamble throw")
    func randomTails() {
        var generator = SplitMix64(state: 0x4B41_4442_4958)
        for major in [UInt16(3), 4] {
            for _ in 0..<2_000 {
                let count = Int.random(in: 0...96, using: &generator)
                let tail = (0..<count).map { _ in UInt8.random(in: .min ... .max, using: &generator) }
                #expect(throws: OuterHeaderError.self) {
                    try OuterHeader(bytes: OuterHeaderTests.preamble(major: major, minor: 1) + tail)
                }
            }
        }
    }

    @Test("Random byte flips in valid headers and dictionaries never trap")
    func mutations() throws {
        var generator = SplitMix64(state: 0x0002_0011)
        for sample in try Self.samples() {
            let end = try OuterHeader(bytes: sample).byteRange.upperBound
            for _ in 0..<2_000 {
                var mutated = Array(sample.prefix(end + 4))
                for _ in 0..<Int.random(in: 1...4, using: &generator) {
                    mutated[Int.random(in: 12..<end, using: &generator)] = UInt8.random(in: .min ... .max, using: &generator)
                }
                // Either outcome is fine; reaching the next line is the assertion.
                _ = try? OuterHeader(bytes: mutated)
            }
        }
        for _ in 0..<5_000 {
            var mutated = VariantDictionaryTests.everyType
            mutated[Int.random(in: 0..<mutated.count, using: &generator)] = UInt8.random(in: .min ... .max, using: &generator)
            if let dictionary = try? VariantDictionary(bytes: mutated) {
                #expect(dictionary.serialized() == mutated)
            }
        }
    }
}
