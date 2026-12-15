// SPDX-License-Identifier: MPL-2.0
import Foundation

extension KDBXTimestamp {
    /// The timestamp of a `Date` (a date picked in the app's editors, LOT-040), to the whole second at or below it:
    /// the format stores whole seconds (XSD `TDateTime`, kdbx_4.html).
    public init(_ date: Date) {
        let seconds = date.timeIntervalSinceReferenceDate.rounded(.down)
        self.init(secondsSinceYearOne: Int64(seconds) + Self.secondsToReferenceDate)
    }
}
