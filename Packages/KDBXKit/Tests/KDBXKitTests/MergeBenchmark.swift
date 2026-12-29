// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit
import Testing

extension DatabaseParseBenchmark {
    /// Two versions of the 5 000-entry vault of the parse benchmark, with 500 entries edited on each side, 50 of them on
    /// both. No budget yet (docs/PERFORMANCE.md); no assertion on time (#157).
    @Test("Merge two versions of a 5 000-entry database")
    func mergeFiveThousandEntries() throws {
        let xml = try Self.syntheticXML(entries: 5_000, stream: DatabaseXMLReaderTests.stream())
        let document = try DatabaseXMLReader.read(
            xml[...], configuration: .init(stream: DatabaseXMLReaderTests.stream(), options: .tests()))
        let base = Database(formatVersion: .init(major: 4, minor: 0), document: document, binaries: [])
        func edited(_ range: Range<Int>, at seconds: Int64) -> Database {
            var database = base
            for index in range {
                let group = index / 100, place = index % 100
                var entry = database.root.groups[group].entries[place]
                var previous = entry
                previous.history = []
                entry.history.append(previous)
                entry.fields[2].value = .plain("Edited \(index) at \(seconds)")
                entry.times?.lastModification?.secondsSinceYearOne += seconds
                database.root.groups[group].entries[place] = entry
            }
            return database
        }
        let mine = edited(0..<500, at: 10), theirs = edited(450..<950, at: 20)
        let clock = ContinuousClock()
        let now = KDBXTimestamp(secondsSinceYearOne: 64_000_000_000)
        var plans: [Duration] = [], merges: [Duration] = []
        for _ in 0..<10 {
            var plan: MergePlan?
            plans.append(try clock.measure { plan = try mine.mergePlan(with: theirs, base: base) })
            let made = try #require(plan)
            #expect(made.conflicts.count == 50)
            var result: MergeResult?
            merges.append(try clock.measure { result = try made.merged(recycleBinName: "Bin", now: now) })
            #expect(result?.summary.entries(.edited) == 500)
        }
        print("BENCHMARK merge 5000 entries: plan \(KDBXPayloadBenchmark.milliseconds(plans.min() ?? .zero)), "
            + "merge \(KDBXPayloadBenchmark.milliseconds(merges.min() ?? .zero)) (best of 10)")
    }
}
