// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import KDBXKit

/// Search across 5 000 entries (docs/PERFORMANCE.md: ≤ 16 ms per keystroke), on the parse benchmark's synthetic
/// document. Opt-in: `KDBXKIT_BENCHMARK=1 swift test -c release -Xswiftc -enable-testing --filter Benchmark`.
@Suite("Benchmark: entry search", .enabled(if: ProcessInfo.processInfo.environment["KDBXKIT_BENCHMARK"] != nil))
struct EntrySearchBenchmark {
    static func entries() throws -> [Entry] {
        let xml = try DatabaseParseBenchmark.syntheticXML(entries: 5_000, stream: DatabaseXMLReaderTests.stream())
        let document = try DatabaseXMLReader.read(xml[...], configuration: .init(stream: DatabaseXMLReaderTests.stream(), options: .init()))
        return DatabaseFixtureTests.entries(document.root).map(\.entry)
    }

    /// Best of `runs` for `body`.
    static func best(_ runs: Int, _ body: () -> Void) -> Duration {
        (0..<runs).map { _ in ContinuousClock().measure(body) }.min() ?? .zero
    }

    @Test("5 000 entries: the folded texts are built once; each keystroke's search ≤ 16 ms")
    func fiveThousandEntries() throws {
        let entries = try Self.entries()
        #expect(entries.count == 5_000)
        var texts: [EntrySearch.Text] = []
        let build = Self.best(10) { texts = entries.map(EntrySearch.Text.init) }
        print("BENCHMARK search index 5000 entries: built in \(KDBXPayloadBenchmark.milliseconds(build)) (best of 10)")
        // No match (every value read to the end), one match, every entry, and two terms.
        for query in ["zzzz", "entry 4999", "e", "example invalid"] {
            let search = EntrySearch(query)
            var count = 0
            let elapsed = Self.best(20) { count = texts.filter(search.matches).count }
            let unindexed = Self.best(3) { _ = entries.filter(search.matches).count }
            print("BENCHMARK search 5000 entries \"\(query)\": \(count) found in \(KDBXPayloadBenchmark.milliseconds(elapsed)) "
                + "(best of 20); folding every entry at each keystroke instead: \(KDBXPayloadBenchmark.milliseconds(unindexed))")
            #expect(elapsed < .milliseconds(16), "\(query)")
        }
    }
}
