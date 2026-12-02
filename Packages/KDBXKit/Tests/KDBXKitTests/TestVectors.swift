// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing

/// One test vector from `Fixtures/vectors/<name>.json`: a flat object of string fields (`id`, `source`, hex values,
/// decimal numbers). Official vectors are kept as data, never as literals in test sources (owner decision: gitleaks).
struct TestVector: Sendable, Decodable, CustomTestStringConvertible {
    let fields: [String: String]

    init(from decoder: any Decoder) throws {
        fields = try decoder.singleValueContainer().decode([String: String].self)
    }

    /// The field as text; empty when absent, so a missing field shows up as a failed expectation.
    func string(_ key: String) -> String { fields[key] ?? "" }
    /// The field as bytes (hex).
    func hex(_ key: String) -> [UInt8] { [UInt8](hex: string(key)) }
    /// The field as a decimal integer; -1 when absent or malformed.
    func int(_ key: String) -> Int { Int(string(key)) ?? -1 }

    var testDescription: String { string("id") }
}

enum TestVectors {
    /// Every vector of `Fixtures/vectors/<name>.json` (a JSON array of objects); empty if the file is missing or
    /// malformed, which the callers' count checks turn into a failure.
    static func load(_ name: String) -> [TestVector] {
        guard let url = Bundle.module.url(forResource: "Fixtures/vectors/\(name)", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let vectors = try? JSONDecoder().decode([TestVector].self, from: data) else { return [] }
        return vectors
    }
}
