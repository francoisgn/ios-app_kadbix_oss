// SPDX-License-Identifier: MPL-2.0
import Foundation

/// Splits and joins tag strings (XSD `Tags`: ';'-separated; KeePassXC 2.7.6 writes ','; KeePass entry help: "separated
/// by commas (or semicolons)"). Public for the editors (LOT-040), which split typed text the same way.
public enum TagList {
    /// The tags of a string: split on ';' and ',', trimmed, empty items dropped.
    public static func split(_ tags: String) -> [String] {
        tags.split(whereSeparator: { $0 == ";" || $0 == "," })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// Tags joined with ';', the XSD's separator: each item split again, trimmed, empty items and repeats dropped.
    static func join(_ tags: [String]) -> String {
        var seen = Set<String>()
        return tags.flatMap(split).filter { seen.insert($0).inserted }.joined(separator: ";")
    }
}
