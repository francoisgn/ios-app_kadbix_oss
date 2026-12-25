// SPDX-License-Identifier: MPL-2.0

/// Building arrays that hold a secret without leaving copies of it in freed memory (AGENTS.md §3.8): an append past the
/// capacity moves an array, and Swift frees the old storage as it is. Either the final size is known and reserved
/// first (`init(secretCount:)`), or the old storage is wiped at each move (`appendSecret`).
///
/// Best effort, as for `SecretBytes`: registers, stack copies and what the platform libraries keep are not reached.
extension Array where Element: FixedWidthInteger {
    /// The array `fill` appends to, reserved for exactly `count` elements, so that no append can move it. A count that
    /// does not match is a programming error, caught by the tests (debug builds).
    init(secretCount count: Int, _ fill: (inout [Element]) -> Void) {
        self = []
        reserveCapacity(count)
        fill(&self)
        assert(self.count == count, "a secret array was reserved for \(count) elements and holds \(self.count)")
    }

    /// Appends one element; when the array must grow, the old storage is wiped (`growSecret`).
    @inline(__always)
    mutating func appendSecret(_ element: Element) {
        if count == capacity { growSecret(by: 1) }
        append(element)
    }

    /// Appends `elements`; when the array must grow, the old storage is wiped (`growSecret`).
    /// Inlined, like the one above: the XML writer calls both for every tag and byte of a save.
    @inline(__always)
    mutating func appendSecret(contentsOf elements: some Collection<Element>, minimumCapacity: Int = 256, limit: Int = .max) {
        let added = elements.count
        if added > capacity - count { growSecret(by: added, minimumCapacity: minimumCapacity, limit: limit) }
        append(contentsOf: elements)
    }

    /// Makes room for `added` more elements, wiping the storage left if the array must grow: the plain appends that
    /// follow, up to that many elements, cannot move it. One check for a whole run of small appends.
    mutating func reserveSecret(adding added: Int) {
        if added > capacity - count { growSecret(by: added) }
    }

    /// Moves the array to a storage at least twice as large with room for `added` more elements, and wipes the old one.
    /// The new capacity asked for is at least `minimumCapacity` and at most `limit`, which the caller has checked the
    /// result fits.
    @inline(never)
    private mutating func growSecret(by added: Int, minimumCapacity: Int = 256, limit: Int = .max) {
        let doubled = capacity > limit / 2 ? limit : Swift.max(2 * capacity, minimumCapacity)
        self = movedSecret(capacity: Swift.max(count + added, Swift.min(doubled, limit)))
    }

    /// A copy of the array in a new storage of `capacity`; this one is left as zeros. Internal so the tests can see it.
    mutating func movedSecret(capacity: Int) -> [Element] {
        var moved = [Element]()
        moved.reserveCapacity(capacity)
        moved += self
        PlatformCrypto.zeroize(&self)
        return moved
    }
}
