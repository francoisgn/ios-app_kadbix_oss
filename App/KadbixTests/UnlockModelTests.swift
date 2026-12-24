// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit
import Testing
@testable import Kadbix

/// The unlock state machine with an injected opener: the password leaves the field once used, a lock during an open
/// cancels it and no late result overwrites the locked state, failures are shown.
@MainActor
@Suite("Unlock model", .timeLimit(.minutes(1)))
struct UnlockModelTests {
    static let file = URL(filePath: "/fixture.kdbx")

    static func database() throws -> Database {
        try DatabaseOpener.openDatabase(
            DatabaseOpenerTests.fixture("pykeepass/kdbx40-argon2d-aes.kdbx"), password: DatabaseOpenerTests.password(),
            options: DatabaseOpener.options())
    }

    static func outline() throws -> DatabaseOutline {
        DatabaseOutline(database: try database())
    }

    /// Records what the opener was given and whether its task was cancelled.
    final class Probe: @unchecked Sendable {
        private let lock = NSLock()
        private var _passwords: [String] = []
        private var _sawCancellation = false
        var passwords: [String] { lock.withLock { _passwords } }
        var sawCancellation: Bool { lock.withLock { _sawCancellation } }
        func record(_ password: String) { lock.withLock { _passwords.append(password) } }
        func cancelled(_ value: Bool) { lock.withLock { _sawCancellation = value } }
    }

    @Test("Choosing a file locks it; unlock hands the password to the opener and clears the field")
    func unlockClearsPassword() async throws {
        let database = try Self.database()
        let outline = DatabaseOutline(database: database)
        let probe = Probe()
        let model = UnlockModel { _, credentials in
            probe.record(credentials.password)
            return .success(.inMemory(database))
        }
        #expect(model.phase == .noFile)
        model.choose(Self.file)
        #expect(model.phase == .locked)
        model.password = "typed"
        model.unlock()
        #expect(model.password.isEmpty)
        #expect(model.phase == .opening)
        await model.openTask?.value
        #expect(probe.passwords == ["typed"])
        #expect(model.phase == .opened(outline))
    }

    @Test("A failure is shown with its reason")
    func failure() async {
        let model = UnlockModel { _, _ in .failure(.wrongPassword) }
        model.choose(Self.file)
        model.unlock()
        await model.openTask?.value
        #expect(model.phase == .failed(.wrongPassword))
    }

    @Test("Lock during an open cancels the open, and its late result does not overwrite the locked state")
    func lockCancels() async throws {
        let database = try Self.database()
        let probe = Probe()
        let (started, startedContinuation) = AsyncStream<Void>.makeStream()
        let (gate, gateContinuation) = AsyncStream<Void>.makeStream()
        let model = UnlockModel { _, _ in
            startedContinuation.yield()
            for await _ in gate { break }
            probe.cancelled(Task.isCancelled)
            return .success(.inMemory(database))
        }
        model.choose(Self.file)
        model.unlock()
        let task = model.openTask
        for await _ in started { break }
        model.lock()
        gateContinuation.yield()
        await task?.value
        #expect(probe.sawCancellation)
        #expect(model.phase == .locked)
        #expect(model.password.isEmpty)
    }

    @Test("Choosing another file during an open cancels it; the late result does not land under the new file")
    func chooseCancels() async throws {
        let database = try Self.database()
        let probe = Probe()
        let (started, startedContinuation) = AsyncStream<Void>.makeStream()
        let (gate, gateContinuation) = AsyncStream<Void>.makeStream()
        let model = UnlockModel { _, _ in
            startedContinuation.yield()
            for await _ in gate { break }
            probe.cancelled(Task.isCancelled)
            return .success(.inMemory(database))
        }
        model.choose(Self.file)
        model.unlock()
        let task = model.openTask
        for await _ in started { break }
        let other = URL(filePath: "/other.kdbx")
        model.choose(other)
        gateContinuation.yield()
        await task?.value
        #expect(probe.sawCancellation)
        #expect(model.fileURL == other)
        #expect(model.phase == .locked)
    }

    @Test("Unlock without a chosen file, or while opening, does nothing")
    func guards() async {
        let probe = Probe()
        let model = UnlockModel { _, credentials in
            probe.record(credentials.password)
            return .failure(.damaged)
        }
        model.unlock()
        #expect(model.phase == .noFile)
        #expect(model.openTask == nil)
        model.choose(Self.file)
        model.unlock()
        model.unlock()
        await model.openTask?.value
        #expect(probe.passwords.count == 1)
    }

    @Test("The default opener reads the file it is given, and reports an unreadable one")
    func defaultOpener() async throws {
        let url = DatabaseOpenerTests.fixtures.appending(path: "pykeepass/kdbx40-argon2d-aes.kdbx")
        let result = await UnlockModel.openFile(url, credentials: .init(password: try DatabaseOpenerTests.password()))
        #expect(result.map { DatabaseOutline(database: $0.database) } == .success(try Self.outline()))
        let missing = await UnlockModel.openFile(url.appending(path: "missing"), credentials: .init(password: ""))
        #expect(missing.failureValue == .unreadable)
    }
}

extension Result {
    /// The error of a failed result, else nil: lets a test compare the failure of a `Result<Database, …>`, whose
    /// success type is not `Equatable`.
    var failureValue: Failure? {
        if case .failure(let error) = self { error } else { nil }
    }
}
