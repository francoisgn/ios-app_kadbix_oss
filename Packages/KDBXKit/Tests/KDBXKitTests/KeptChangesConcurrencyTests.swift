// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import KDBXKit

/// Calls from two threads at once, as a save's queue and the app make them. No wait and no sleep: the other thread calls again and
/// again while a copy is kept, in enough rounds that a call without the store's lock fails one of them.
struct KeptChangesConcurrencyTests {
    /// What the other thread does meanwhile.
    enum Other: CaseIterable {
        case sweep, move, removeRow, removeOpen, list, rows
        var removes: Bool { self == .removeRow || self == .removeOpen }
        /// Without the store's lock, a removal that falls inside a write is rarer than the rest.
        var rounds: Int { removes ? 1_000 : 200 }
    }

    /// What two threads share.
    private final class Shared: @unchecked Sendable {
        private let lock = NSLock()
        private var _isDone = false
        private var _failures: [String] = []
        var isDone: Bool { get { lock.withLock { _isDone } } set { lock.withLock { _isDone = newValue } } }
        var failures: [String] { lock.withLock { _failures } }

        func check(_ body: () throws -> String?) {
            let failure: String?
            do { failure = try body() } catch { failure = "\(error)" }
            if let failure { lock.withLock { _failures.append(failure) } }
        }
    }

    /// The store under test, and where its copies are.
    private struct Place {
        let store: KeptChangesStore
        let row: UUID
        let open: UUID
        let moved = UUID()

        /// One call of the other thread; what is wrong, if anything.
        func call(_ other: Other) throws -> String? {
            switch other {
            case .sweep: store.sweep()
            case .move: try store.move(row: row, to: moved)
            case .removeRow: try store.remove(row: row)
            case .removeOpen: try store.remove(row: row, open: open)
            case .list: if try store.list(row: row).isEmpty { return "the copy is not listed" }
            case .rows: if try store.rows() != [row] { return "the row is not listed" }
            }
            return nil
        }

        /// Between two rounds, when nothing runs: the copy just kept is there unless it was removed, and each one has its base.
        func state(after other: Other, kept contents: Data) throws -> String? {
            let row = other == .move ? moved : row
            if other == .move { try store.move(row: self.row, to: moved) }
            let copies = try store.list(row: row).flatMap(\.copies)
            for copy in copies where try store.base(of: copy) == nil { return "a copy without its base" }
            guard !other.removes else { return nil }
            return try copies.first.map { try store.changes(of: $0) } == contents ? nil : "the copy is lost"
        }
    }

    @Test("While a save keeps its changes, another thread changes or reads the store: no copy is lost, none loses its base",
          arguments: Other.allCases)
    func whileKeeping(other: Other) throws {
        let setup = KeptChangesStoreTests.Setup()
        let place = Place(store: setup.store, row: setup.row, open: setup.open)
        let bases = try [KeptChangesStoreTests.Setup.base.get(), KeptChangesStoreTests.Setup.otherBase.get()]
        let shared = Shared()
        try setup.keep("before", at: 0)
        for round in 1...other.rounds {
            let file = KeptChangesStoreTests.Setup.file("\(round)")
            shared.isDone = false
            DispatchQueue.concurrentPerform(iterations: 2) { thread in
                if thread == 0 {
                    shared.check {
                        try place.store.keep(
                            file, base: bases[round % 2], row: place.row, open: place.open, at: Date(timeIntervalSince1970: Double(round)))
                        return nil
                    }
                    shared.isDone = true
                } else {
                    // Bounded: on a busy machine the two can run one after the other.
                    for _ in 0..<50 where !shared.isDone { shared.check { try place.call(other) } }
                }
            }
            shared.check { try place.state(after: other, kept: file.contents) }
        }
        #expect(shared.failures.isEmpty, "\(shared.failures.count): \(shared.failures.prefix(3))")
    }
}
