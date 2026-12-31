// SPDX-License-Identifier: MPL-2.0
import Foundation

/// What differs between the two versions of an entry or a group, for a screen to name (#41): never a value.
public enum MergeDifference: Sendable, Hashable {
    /// A group's name.
    case name
    /// A group's notes.
    case notes
    /// The entry's field with this key; the five standard ones first, then the others in document order.
    case field(String)
    case attachments, icon, expiry, tags
    /// What Kadbix keeps and does not show: colours, override URL, auto-type, plugin data and the like.
    case other
}

extension MergePlan {
    /// What the merge sees as different between the two versions of an entry or a group: empty exactly when it takes them for the
    /// same. Empty too when one version does not have the object, and for a setting.
    public func differences(_ subject: MergeSubject) -> [MergeDifference] {
        guard let key = engine.key(subject), let mine = engine.mine.nodes[key], let theirs = engine.theirs.nodes[key],
              mine.content != theirs.content else { return [] }
        if let first = mine.entry, let second = theirs.entry {
            return MergeDigester.differences(first, engine.mine.digester, second, engine.theirs.digester)
        }
        guard let first = mine.group, let second = theirs.group else { return [] }
        return MergeDigester.differences(first, second)
    }

    /// When one version of an object was last changed, as that version says, or of a setting that the two versions do not have alike;
    /// nil without a date, and for a setting that is the same in both.
    public func lastChange(of subject: MergeSubject, on side: MergeSide) -> KDBXTimestamp? {
        if case .setting(let setting) = subject {
            let times = engine.settings.first { $0.setting == setting }?.times
            return side == .mine ? times?.mine : times?.theirs
        }
        return engine.key(subject).flatMap { engine.tree(side).nodes[$0]?.times?.lastModification }
    }
}

extension MergeDigester {
    /// Part by part, with what `content(of:)` compares as a whole. `MergeDifferenceTests` holds the two together.
    static func differences(_ mine: Entry, _ one: Self, _ theirs: Entry, _ two: Self) -> [MergeDifference] {
        let values = (mine: seenValues(mine), theirs: seenValues(theirs))
        // By their bytes, as the digest: two spellings of one accent are equal strings, and two keys.
        var seen = Set<[UInt8]>()
        let keys = (standardOrder + (mine.fields + theirs.fields).map(\.key)).filter { seen.insert(Array($0.utf8)).inserted }
        var found = keys.filter { values.mine[Array($0.utf8)] != values.theirs[Array($0.utf8)] }.map(MergeDifference.field)
        func compare(_ difference: MergeDifference, _ write: (Self, Entry, inout CanonicalWriter) -> Void) {
            if digest({ write(one, mine, &$0) }) != digest({ write(two, theirs, &$0) }) { found.append(difference) }
        }
        compare(.attachments) { $0.attachments(of: $1, into: &$2) }
        compare(.icon) { $0.icon($1.iconID, custom: $1.customIconUUID, standard: 0, into: &$2) }
        compare(.expiry) { $0.expiry($1.times, into: &$2) }
        compare(.tags) { $2.tags($1.tagList) }
        compare(.other) { $0.unshown(of: $1, into: &$2) }
        return found
    }

    static func differences(_ mine: Group, _ theirs: Group) -> [MergeDifference] {
        let digester = MergeDigester(pool: [])
        var found: [MergeDifference] = []
        func compare(_ difference: MergeDifference, _ write: (Group, inout CanonicalWriter) -> Void) {
            if digest({ write(mine, &$0) }) != digest({ write(theirs, &$0) }) { found.append(difference) }
        }
        compare(.name) { $1.text($0.name) }
        compare(.notes) { $1.data(normalized(.plain($0.notes))) }
        compare(.icon) { digester.icon($0.iconID, custom: $0.customIconUUID, standard: 48, into: &$1) }
        compare(.expiry) { digester.expiry($0.times, into: &$1) }
        compare(.tags) { $1.tags($0.tagList) }
        compare(.other) { digester.unshown(of: $0, into: &$1) }
        return found
    }

    /// The digests of the values under each key: a malformed file can repeat one.
    private static func seenValues(_ entry: Entry) -> [[UInt8]: [[UInt8]]] {
        entry.fields.reduce(into: [:]) { values, field in
            guard !isUnseen(field) else { return }
            var value = normalized(field.value)
            defer { PlatformCrypto.zeroize(&value) }
            values[Array(field.key.utf8), default: []].append(digest { $0.data(value) })
        }
    }

    private static func digest(_ write: (inout CanonicalWriter) -> Void) -> [UInt8] {
        var writer = CanonicalWriter()
        write(&writer)
        return writer.finish()
    }

    private static let standardOrder = ["Title", "UserName", "Password", "URL", "Notes"]
}
