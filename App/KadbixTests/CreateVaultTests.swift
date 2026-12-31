// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit
import Testing
@testable import Kadbix

/// Creating a vault (LOT-043): what the sheet accepts, each way a creation ends, and what leaves memory when the app
/// leaves the screen or locks. The system's dialog is played by moving the file, as it does.
@MainActor
@Suite("Create a vault", .timeLimit(.minutes(2)))
struct CreateVaultTests {
    /// A folder for the temporary file and one for the vault, and what was handed over.
    @MainActor
    final class Bench {
        let sandbox: VaultsModelTests.Sandbox
        var created: [CreateVaultModel.Created] = []
        var temporary: URL { sandbox.folder.appending(path: "tmp") }

        init() throws { sandbox = try VaultsModelTests.Sandbox() }

        func model(
            prepare: @escaping CreateVaultModel.Preparer = CreateVaultTests.prepareLight,
            check: @escaping CreateVaultModel.Checker = CreateVaultModel.checkFile, pause: Duration = .zero
        ) -> CreateVaultModel {
            CreateVaultModel(
                name: "Test", prepare: prepare, check: check, folder: temporary, pause: pause, created: { self.created.append($0) })
        }

        /// The folders left by the creations in the temporary folder.
        func leftovers() -> [String] {
            (try? FileManager.default.contentsOfDirectory(atPath: temporary.path(percentEncoded: false))) ?? []
        }

        /// The dialog: moves the file where the user said, then answers. `altered`: what the storage service made of it.
        func place(_ model: CreateVaultModel, altered: (Data) -> Data = { $0 }) async throws -> URL {
            let file = try #require(model.temporaryFile)
            let url = sandbox.folder.appending(path: file.lastPathComponent)
            try altered(Data(contentsOf: file)).write(to: url)
            try FileManager.default.removeItem(at: file)
            model.isChoosingPlace = false
            model.placed(.success(url))
            await model.task?.value
            return url
        }
    }

    static func fill(_ model: CreateVaultModel, _ password: String = "correct horse") {
        model.typed(password, shown: false)
        model.confirmation = password
    }

    static func holdMainActor() { Thread.sleep(forTimeInterval: 0.2) }

    static func encrypted(_ model: CreateVaultModel) async {
        model.create()
        #expect(model.step == .encrypting)
        await model.task?.value
    }

    // MARK: Fields

    @Test("The button is off until there is a name, and a password repeated the same or none at all")
    func problems() throws {
        let model = try Bench().model()
        #expect(model.problem == nil, "left empty: allowed, with a warning and a question")
        model.confirmation = "a secret"
        #expect(model.problem == .mismatch, "typed in the second field only")
        model.confirmation = ""
        model.typed("a secret", shown: false)
        #expect(model.problem == .notRepeated)
        model.confirmation = "a secre"
        #expect(model.problem == .mismatch)
        model.create()
        #expect(model.step == .editing)
        model.confirmation = "a secret"
        #expect(model.problem == nil && model.canCreate)
        model.name = "  "
        #expect(model.problem == .noName)
        model.name = "a\u{1}"
        #expect(model.problem == .unwritableName)
    }

    @Test("Two spellings of a letter are two passwords: composed and decomposed do not match")
    func normalisation() throws {
        let model = try Bench().model()
        model.typed("\u{E9}", shown: false)
        model.confirmation = "e\u{301}"
        #expect(model.problem == .mismatch)
        // Typed over: the new spelling is the password, and its repetition is asked for in that spelling.
        model.passwordShown()
        model.typed("e\u{301}", shown: false)
        #expect(Array(model.password.utf8) == Array("e\u{301}".utf8) && model.needsConfirmation)
        #expect(model.problem == nil)
    }

    @Test("Closing asks first once something was typed or chosen")
    func changes() throws {
        let model = try Bench().model()
        #expect(!model.hasChanges)
        model.name = "Other"
        #expect(model.hasChanges)
        model.name = "Test"
        model.keyFileURL = URL(filePath: "/any.key")
        #expect(model.hasChanges)
        model.keyFileURL = nil
        model.typed("a", shown: false)
        #expect(model.hasChanges)
    }

    @Test("A password seen in clear needs no second typing; changed while hidden, it does again")
    func seen() throws {
        let model = try Bench().model()
        model.typed("a secret", shown: false)
        model.passwordShown()
        #expect(!model.needsConfirmation && model.canCreate)
        model.typed("a secret!", shown: true)
        #expect(!model.needsConfirmation)
        // The hidden field setting the same text again is not a change.
        model.typed("a secret!", shown: false)
        #expect(!model.needsConfirmation)
        model.typed("a secret!!", shown: false)
        #expect(model.needsConfirmation && !model.canCreate)
    }

    @Test("A generated password keeps its exact strength until it is edited")
    func generated() throws {
        let model = try Bench().model()
        model.use("six-words-that-were-drawn-here", bits: 77.5)
        #expect(model.isStrengthExact && model.strengthBits == 77.5 && model.canCreate)
        model.typed("six-words-that-were-drawn-her", shown: true)
        #expect(!model.isStrengthExact && model.strengthBits > 77.5)
    }

    @Test("A request shows no password")
    func requestDescription() {
        let request = CreateVaultModel.Request(name: "n", password: "hunter2", keyFile: nil)
        var dumped = ""
        dump(request, to: &dumped)
        #expect(!"\(request) \(String(reflecting: request)) \(dumped)".contains("hunter2"))
    }

    // MARK: The whole way

    @Test("Created: the file has the vault's name, opens with the password alone, and nothing is left behind")
    func created() async throws {
        let bench = try Bench()
        let model = bench.model()
        Self.fill(model)
        await Self.encrypted(model)
        #expect(model.step == .choosingPlace && model.isChoosingPlace)
        #expect(model.temporaryFile?.lastPathComponent == "Test.kdbx")
        #expect(bench.created.isEmpty, "not created before it is read back")
        let url = try await bench.place(model)
        let made = try #require(bench.created.first)
        #expect(bench.created.count == 1 && model.failure == nil)
        #expect(made.url == url && made.password == "correct horse")
        var dumped = ""
        dump(made, to: &dumped)
        #expect(!"\(made) \(String(reflecting: made)) \(dumped)".contains("correct horse"))
        #expect(made.vault.database.meta.databaseName == "Test")
        #expect(model.password.isEmpty && model.confirmation.isEmpty)
        #expect(bench.leftovers().isEmpty)
        let opened = try await UnlockModel.openFile(url, credentials: .init(password: "correct horse")).get()
        #expect(opened.database.root.uuid == made.vault.database.root.uuid)
        #expect(opened.saving.fingerprint.sameContents(as: made.vault.saving.fingerprint))
        let wrong = await UnlockModel.openFile(url, credentials: .init(password: "Correct horse"))
        #expect(throws: DatabaseOpenError.wrongPassword) { try wrong.get() }
    }

    @Test("With a key file, the vault needs both")
    func keyFile() async throws {
        let bench = try Bench()
        let model = bench.model()
        Self.fill(model)
        let keyFile = try bench.sandbox.file("any.key")
        model.keyFileURL = keyFile
        await Self.encrypted(model)
        let url = try await bench.place(model)
        #expect(bench.created.first?.keyFile == keyFile)
        _ = try await UnlockModel.openFile(url, credentials: .init(password: "correct horse", keyFile: keyFile)).get()
        let without = await UnlockModel.openFile(url, credentials: .init(password: "correct horse"))
        #expect(throws: DatabaseOpenError.wrongPassword) { try without.get() }
    }

    @Test("A key file that cannot be read: said, no file is made, and the fields stay")
    func missingKeyFile() async throws {
        let bench = try Bench()
        let model = bench.model()
        Self.fill(model)
        model.keyFileURL = bench.sandbox.folder.appending(path: "gone.key")
        await Self.encrypted(model)
        #expect(model.failure == .keyFile(.keyFileUnreadable) && model.step == .editing)
        #expect(!model.isChoosingPlace && bench.leftovers().isEmpty)
        #expect(model.password == "correct horse")
    }

    // MARK: Leaving

    @Test("The app leaves the screen: the typed passwords go, the name stays")
    func leaving() throws {
        let model = try Bench().model()
        Self.fill(model)
        model.passwordShown()
        model.clearFields()
        #expect(model.password.isEmpty && model.confirmation.isEmpty && model.needsConfirmation)
        #expect(model.name == "Test")
    }

    @Test("A lock during the encryption stops it: no file, no dialog")
    func lockWhileEncrypting() async throws {
        let bench = try Bench()
        let model = bench.model()
        Self.fill(model)
        model.create()
        model.lock()
        await model.task?.value
        #expect(model.step == .editing && !model.isChoosingPlace && model.failure == nil)
        #expect(bench.leftovers().isEmpty && model.password.isEmpty)
    }

    @Test("A lock while the dialog is up drops the key: the file that lands is said to be unchecked, not created")
    func lockWhileChoosing() async throws {
        let bench = try Bench()
        let model = bench.model()
        Self.fill(model)
        await Self.encrypted(model)
        model.lock()
        let url = try await bench.place(model)
        #expect(model.failure == .unchecked && bench.created.isEmpty)
        // The file itself is whole.
        _ = try await UnlockModel.openFile(url, credentials: .init(password: "correct horse")).get()
    }
}

/// Ways to fail.
extension CreateVaultTests {
    @Test("The dialog cancelled: back to the sheet, no file left, and a second try works")
    func cancelledDialog() async throws {
        let bench = try Bench()
        let model = bench.model()
        Self.fill(model)
        await Self.encrypted(model)
        model.isChoosingPlace = false
        model.placeCancelled()
        #expect(model.step == .editing && model.failure == nil && model.canCreate)
        #expect(bench.leftovers().isEmpty && bench.created.isEmpty)
        // A dialog that goes away without an answer: Cancel gives the sheet back.
        await Self.encrypted(model)
        model.isChoosingPlace = false
        model.stop()
        #expect(model.step == .editing && bench.leftovers().isEmpty)
        await Self.encrypted(model)
        _ = try await bench.place(model)
        #expect(bench.created.count == 1)
    }

    @Test("The system cannot put the file there: said by its cause, no file left")
    func notPlaced() async throws {
        let bench = try Bench()
        let model = bench.model()
        Self.fill(model)
        await Self.encrypted(model)
        model.isChoosingPlace = false
        model.placed(.failure(CocoaError(.fileWriteOutOfSpace)))
        #expect(model.failure == .notPlaced(.noSpace) && model.step == .editing)
        #expect(bench.leftovers().isEmpty && bench.created.isEmpty)
        // A cancel told as an error is still a cancel.
        await Self.encrypted(model)
        model.isChoosingPlace = false
        model.placed(.failure(CocoaError(.userCancelled)))
        #expect(model.failure == nil && model.step == .editing && bench.leftovers().isEmpty)
    }

    @Test("A file cut short is deleted, and nothing is created")
    func cutShort() async throws {
        let bench = try Bench()
        let model = bench.model()
        Self.fill(model)
        await Self.encrypted(model)
        let url = try await bench.place(model) { $0.prefix(200) }
        #expect(model.failure == .engine(.incomplete(removed: true)))
        #expect(!FileManager.default.fileExists(atPath: url.path(percentEncoded: false)))
        #expect(bench.created.isEmpty)
    }

    @Test("Another file at that place is not touched, and nothing is created")
    func anotherFile() async throws {
        let bench = try Bench()
        let model = bench.model()
        Self.fill(model)
        await Self.encrypted(model)
        let other = try Data(contentsOf: VaultOpenTests.vault(bench.sandbox))
        let url = try await bench.place(model) { _ in other }
        #expect(model.failure == .engine(.otherContents) && bench.created.isEmpty)
        #expect(try Data(contentsOf: url) == other)
    }

    @Test("Stopped while a storage service does not answer: the sheet comes back at once and says that it was not checked")
    func stopped() async throws {
        let bench = try Bench()
        let started = TestEvent(), release = TestEvent()
        let model = bench.model(check: { _, _, _ in
            started.signal()
            _ = await release.wait()
            return .failure(.unchecked)
        })
        Self.fill(model)
        await Self.encrypted(model)
        let file = try #require(model.temporaryFile)
        model.isChoosingPlace = false
        model.placed(.success(file))
        #expect(await started.wait())
        #expect(model.step == .checking)
        model.stop()
        await model.task?.value
        #expect(model.failure == .unchecked && model.step == .editing && bench.created.isEmpty)
        release.signal()
    }

    @Test("Cancel once the check had its answer, before the sheet heard it: not created all the same")
    func cancelledAtTheEnd() async throws {
        let bench = try Bench()
        let checked = TestEvent(), answer = Meeting("the sheet waits for the check")
        let model = bench.model(check: { url, prepared, control in
            let result = await CreateVaultModel.checkFile(url, prepared, control)
            checked.signal()
            answer.wait()
            return result
        })
        Self.fill(model)
        await Self.encrypted(model)
        let file = try #require(model.temporaryFile)
        let url = bench.sandbox.folder.appending(path: file.lastPathComponent)
        try FileManager.default.moveItem(at: file, to: url)
        model.isChoosingPlace = false
        model.placed(.success(url))
        #expect(await checked.wait())
        // The answer comes while this holds the main actor, so the sheet hears it after Cancel. Were it later, Cancel would
        // simply come first: the result is the same.
        answer.signal()
        Self.holdMainActor()
        model.stop()
        await model.task?.value
        #expect(model.failure == .unchecked && bench.created.isEmpty)
        #expect(FileManager.default.fileExists(atPath: url.path(percentEncoded: false)))
    }

    @Test("A part already deleted when the app locks is said to be deleted, not to be opened and checked")
    func lockAfterCleanup() async throws {
        let bench = try Bench()
        let started = TestEvent(), release = TestEvent()
        let model = bench.model(check: { _, _, control in
            // As the vault file does once it deletes: from there it cannot be stopped.
            _ = control.beginReplace()
            started.signal()
            _ = await release.wait()
            return .failure(.engine(.incomplete(removed: true)))
        })
        Self.fill(model)
        await Self.encrypted(model)
        let file = try #require(model.temporaryFile)
        model.isChoosingPlace = false
        model.placed(.success(file))
        #expect(await started.wait())
        model.lock()
        release.signal()
        await model.task?.value
        #expect(model.failure == .engine(.incomplete(removed: true)) && bench.created.isEmpty)
    }
}

/// The name of a new vault's file.
@Suite("New vault file name")
struct NewVaultFileNameTests {
    @Test("The file name: what a file name cannot hold is replaced, never hidden nor empty, one extension", arguments: [
        ("Family", "Family.kdbx"), ("a/b:c\\d", "a-b-c-d.kdbx"), ("..hidden", "hidden.kdbx"), ("///", "---.kdbx"), ("...", "Vault.kdbx"),
        ("old.KDBX", "old.kdbx"), ("Été 🔐", "Été 🔐.kdbx"), ("two\nlines", "two-lines.kdbx")
    ])
    func fileNames(vault: String, file: String) {
        #expect(NewVaultFolder.fileName(for: vault) == file)
    }

    @Test("A very long name still makes a file")
    func longName() {
        let name = NewVaultFolder.fileName(for: String(repeating: "é", count: 500))
        #expect(name.utf8.count <= 255 && name.hasSuffix(".kdbx"))
    }
}
