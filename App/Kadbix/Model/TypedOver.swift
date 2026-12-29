// SPDX-License-Identifier: MPL-2.0
import KDBXKit

/// The hidden values that typing replaced, so that the editor can say it and put them back (#217, docs/DECISIONS.md
/// entry.typed_over). iOS empties a secure field at the first key after it takes the focus, and shows only dots: nobody
/// sees that the whole value went. In memory only, for as long as the editor.
struct TypedOver {
    private var lost: [(field: EntryDraftFieldRef, value: String)] = []

    /// The user typed in a hidden field: `old` is kept when more than one of its characters went at once. True: it is.
    mutating func typed(_ new: String, over old: String, in field: EntryDraftFieldRef) -> Bool {
        guard !settle(new, in: field), Self.replaces(new, old) else { return false }
        lost.append((field, old))
        return true
    }

    /// A lost value that is there again is not lost any more, nor what was lost after it. True: it was one.
    @discardableResult
    mutating func settle(_ text: String, in field: EntryDraftFieldRef) -> Bool {
        guard let again = lost.firstIndex(where: { $0.field == field && Self.same($0.value, text) }) else { return false }
        lost = lost.enumerated().filter { $0.offset < again || $0.element.field != field }.map(\.element)
        return true
    }

    /// Byte for byte, as the file keeps a value: for `==`, "é" is the same in one character or in two.
    private static func same(_ one: String, _ other: String) -> Bool { one.utf8.elementsEqual(other.utf8) }

    /// The last value lost in this field, unless it is there again.
    func value(of field: EntryDraftFieldRef, now current: String) -> String? {
        lost.last { $0.field == field }.flatMap { Self.same($0.value, current) ? nil : $0.value }
    }

    /// The last value lost in this field, no longer kept: one lost before it is offered next.
    mutating func take(_ field: EntryDraftFieldRef) -> String? {
        lost.lastIndex { $0.field == field }.map { lost.remove(at: $0).value }
    }

    /// The field got a value that the user chose: nothing to put back.
    mutating func forget(_ field: EntryDraftFieldRef) {
        lost.removeAll { $0.field == field }
    }

    /// Typing adds characters at one place, or removes one; a key in a field that was just emptied leaves nothing of the rest.
    static func replaces(_ new: String, _ old: String) -> Bool {
        let start = zip(old, new).prefix { $0 == $1 }.count
        let end = zip(old.dropFirst(start).reversed(), new.dropFirst(start).reversed()).prefix { $0 == $1 }.count
        return old.count - start - end > 1
    }
}
