// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import KDBXKit

/// What a typed password would be worth, drawn at random (LOT-043): length and kinds of characters, as ANSSI-PG-078 table 3 counts
/// it for a password drawn at random; runs and sequences add nothing.
struct PasswordEstimateTests {
    @Test("Length × log2 of the characters of the kinds used", arguments: [
        ("", 0.0), ("k", 26), ("kw", 26), ("kW", 52), ("kW7", 62), ("kW7!", 94), ("k w", 58), ("éà", 26), ("日本", 32)
    ])
    func kinds(password: String, pool: Double) {
        let expected = pool == 0 ? 0 : Double(password.count) * log2(pool)
        #expect(abs(PasswordStrength.estimatedBits(typed: password) - expected) < 0.001)
    }

    @Test("Runs and sequences count for their first two characters", arguments: [
        ("aaaaaaaaaaaaaaaaaaaaaaaaaaaaaa", "aa"), ("12345678", "12"), ("87654321", "87"), ("abcdefgh", "ab")
    ])
    func sequences(password: String, worth: String) {
        #expect(PasswordStrength.estimatedBits(typed: password) == PasswordStrength.estimatedBits(typed: worth))
    }

    @Test("Close to the exact entropy of what the generator draws at random, on average")
    func generated() throws {
        let values = try (0..<200).map { _ in try PasswordGenerator.random(.standard) }
        let mean = values.map { PasswordStrength.estimatedBits(typed: $0.value) }.reduce(0, +) / 200
        let exact = try #require(values.first).entropyBits
        #expect(abs(mean - exact) < exact * 0.05)
    }

    @Test("A megabyte pasted by mistake is still measured")
    func long() {
        #expect(PasswordStrength.estimatedBits(typed: String(repeating: "aZ3!", count: 250_000)) > 1_000)
    }
}
