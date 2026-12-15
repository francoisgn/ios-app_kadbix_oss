// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit
import Testing

/// LOT-040 part 2: what the app's editors convert through the engine's public API (no `@testable`): a picked date to
/// a KDBX timestamp (XSD `TDateTime`, whole seconds), and typed tags to a tag list (XSD `Tags`, KeePass entry help:
/// "separated by commas (or semicolons)").
@Suite("Editor values")
struct EditorValueTests {
    @Test("A date becomes the timestamp of its whole second, and reads back as the same date")
    func timestampFromDate() {
        let date = Date(timeIntervalSinceReferenceDate: 1_000_000)
        let stamp = KDBXTimestamp(date)
        #expect(stamp.secondsSinceYearOne == 63_113_904_000 + 1_000_000)
        #expect(stamp.date == date)
        // A fraction of a second is dropped (the format stores whole seconds), also before 2001.
        #expect(KDBXTimestamp(Date(timeIntervalSinceReferenceDate: 10.9)).secondsSinceYearOne == 63_113_904_010)
        #expect(KDBXTimestamp(Date(timeIntervalSinceReferenceDate: -0.5)).secondsSinceYearOne == 63_113_903_999)
    }

    @Test("Typed tags split on commas and semicolons, trimmed, empty items dropped")
    func tagsFromText() {
        #expect(TagList.split(" web, mail;; bank ,") == ["web", "mail", "bank"])
        #expect(TagList.split("  ").isEmpty)
    }
}

/// Review of #211 (CodeRabbit): a timestamp the reader accepts at the edge of `Int64` reads as a date without trapping;
/// the reader keeps any binary `TDateTime` (XMLValue), and the detail and the editor convert stored times.
@Suite("Timestamp edges")
struct TimestampEdgeTests {
    @Test("Int64.min and Int64.max read as dates far in the past and the future, in order, without overflow")
    func extremes() {
        let low = KDBXTimestamp(secondsSinceYearOne: .min).date
        let high = KDBXTimestamp(secondsSinceYearOne: .max).date
        #expect(low < Date.distantPast)
        #expect(high > Date.distantFuture)
        #expect(KDBXTimestamp(secondsSinceYearOne: 63_113_904_000).date == Date(timeIntervalSinceReferenceDate: 0))
    }
}
