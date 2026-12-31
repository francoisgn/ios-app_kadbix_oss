// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit
import Observation

/// Creating a vault (LOT-043, docs/lots/LOT-043-create-vault.md): the sheet's fields, then encrypt and verify in memory,
/// let the system's dialog put the file in its place, read it back, compare and decrypt. Only then is it handed over as
/// created. The typed passwords leave memory when the app leaves the screen; the key too when the app locks.
@MainActor
@Observable
final class CreateVaultModel: Identifiable {
    enum Step: Equatable {
        case editing
        /// The key derivation and the check in memory.
        case encrypting
        /// The file waits for the system's dialog.
        case choosingPlace
        /// The file is in its place and is being read back.
        case checking
    }

    /// Why "Choose Where to Save…" is off.
    enum Problem: Equatable {
        case noName, unwritableName, notRepeated, mismatch
    }

    /// What an empty master password means for the vault. Allowed, once the user has confirmed it (owner, 2026-12-29, #42).
    enum EmptyPassword: Equatable {
        /// No key file either: whoever has the file can open it.
        case opensForAnyone
        /// The key file alone protects it.
        case keyFileAlone
    }

    /// Why no vault was created, or why it is not confirmed.
    enum Failure: Error, Equatable {
        case keyFile(DatabaseOpenError)
        case notPlaced(VaultStorageError)
        case engine(VaultCreateError)
        /// The user stopped waiting, or the app locked, once the file was in its place: it was not read back.
        case unchecked
    }

    /// What the sheet asks for. It holds the password, and shows nothing of it.
    struct Request: Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
        let name: String
        let password: String
        let keyFile: URL?

        var description: String { "Request(keyFile: \(keyFile != nil))" }
        var debugDescription: String { description }
        var customMirror: Mirror { Mirror(self, children: ["hasKeyFile": keyFile != nil], displayStyle: .struct) }
    }

    /// The verified file and the key that opens it (`CompositeKey` shows nothing of itself).
    struct Prepared: Sendable {
        let file: NewVaultFile
        let key: CompositeKey
    }

    /// A vault that was read back and decrypted, for the session to open. It holds the password, and shows nothing of it.
    struct Created: Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
        let url: URL
        let keyFile: URL?
        let vault: OpenedVault
        /// For the offer of Face ID / Touch ID; empty when the vault has none, or when the field was cleared meanwhile.
        var password: String

        var description: String { "Created(keyFile: \(keyFile != nil))" }
        var debugDescription: String { description }
        var customMirror: Mirror { Mirror(self, children: ["hasKeyFile": keyFile != nil], displayStyle: .struct) }
    }

    typealias Preparer = @Sendable (Request, SaveControl) async -> Result<Prepared, Failure>
    typealias Checker = @Sendable (URL, Prepared, SaveControl) async -> Result<OpenedVault, Failure>

    var name: String
    private let proposedName: String
    private(set) var password = ""
    var confirmation = ""
    /// The password was on screen in clear since its last change: no need to type it twice.
    private(set) var wasSeen = false
    /// The exact entropy of a password that comes from the generator; nil once it is edited.
    private var generatedBits: Double?
    var keyFileURL: URL?
    /// The question before a vault is created without a master password, while it is up.
    var emptyPasswordQuestion: EmptyPassword?
    /// `emptyPassword` when the encryption started.
    private var emptyPasswordInMaking: EmptyPassword?
    private(set) var step = Step.editing
    private(set) var failure: Failure?
    /// The system's dialog is up. The system clears it before it says how the dialog ended.
    var isChoosingPlace = false
    /// The file the dialog moves.
    private(set) var temporaryFile: URL?
    /// Kept from the encryption to the check; dropped by a lock.
    private var prepared: Prepared?
    /// The step under way, which the user can stop.
    private var control: SaveControl?
    /// The work under way (tests await it).
    private(set) var task: Task<Void, Never>?

    private let prepare: Preparer
    private let check: Checker
    private let folder: URL
    /// What is left to the question's alert to go away.
    private let pause: Duration
    /// Told where the file is as soon as the system says that it is in its place.
    private let landed: @MainActor (URL) -> Void
    /// Given the vault once it is created.
    private let created: @MainActor (Created) -> Void

    init(
        name: String = String(localized: "My Vault"), prepare: @escaping Preparer = CreateVaultModel.prepareFile,
        check: @escaping Checker = CreateVaultModel.checkFile, folder: URL = FileManager.default.temporaryDirectory,
        pause: Duration = SaveFailureAlert.pause, landed: @escaping @MainActor (URL) -> Void = { _ in },
        created: @escaping @MainActor (Created) -> Void
    ) {
        self.name = name
        proposedName = name
        self.landed = landed
        self.prepare = prepare
        self.check = check
        self.folder = folder
        self.pause = pause
        self.created = created
    }

    // MARK: Fields

    /// The password field changed; `shown`: it was in clear.
    func typed(_ text: String, shown: Bool) {
        // By bytes, as the key is made: `==` takes a composed and a decomposed letter as equal.
        guard !text.utf8.elementsEqual(password.utf8) else { return }
        password = text
        wasSeen = shown
        generatedBits = nil
    }

    /// The eye button showed the password.
    func passwordShown() { wasSeen = true }

    /// "Use Password" in the generator, where it was in clear.
    func use(_ generated: String, bits: Double) {
        password = generated
        confirmation = ""
        wasSeen = true
        generatedBits = bits
    }

    var needsConfirmation: Bool { !wasSeen }

    /// What the strength meter shows: exact for a generated password, else an estimate.
    var strengthBits: Double { generatedBits ?? PasswordStrength.estimatedBits(typed: password) }
    var isStrengthExact: Bool { generatedBits != nil }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var problem: Problem? {
        if trimmedName.isEmpty { return .noName }
        if !Group(name: trimmedName).unwritableFields.isEmpty { return .unwritableName }
        // Left empty is a choice: the form warns, and `create()` asks. Something in the second field alone is a mistake.
        guard needsConfirmation, !password.isEmpty || !confirmation.isEmpty else { return nil }
        if confirmation.isEmpty { return .notRepeated }
        // Byte for byte, as the key is made: `==` takes a composed and a decomposed letter as equal.
        return confirmation.utf8.elementsEqual(password.utf8) ? nil : .mismatch
    }

    /// The master password is left empty: what that means; nil: there is one. While a vault is made, it is about that vault:
    /// the field can be erased meanwhile.
    var emptyPassword: EmptyPassword? {
        if isBusy { return emptyPasswordInMaking }
        guard password.isEmpty else { return nil }
        return keyFileURL == nil ? .opensForAnyone : .keyFileAlone
    }

    /// Something was typed or chosen: closing the sheet asks first.
    var hasChanges: Bool { !password.isEmpty || !confirmation.isEmpty || keyFileURL != nil || name != proposedName }

    var isBusy: Bool { step != .editing }
    var canCreate: Bool { problem == nil && !isBusy }

    // MARK: Steps

    /// "Choose Where to Save…": encrypts and verifies, then shows the system's dialog. Without a master password, asks first.
    func create() {
        guard canCreate else { return }
        if let emptyPassword { emptyPasswordQuestion = emptyPassword } else { encrypt() }
    }

    /// "Continue Without Password", in answer to `asked`: goes on only if that is still what the vault would be.
    func createWithoutPassword(_ asked: EmptyPassword) {
        emptyPasswordQuestion = nil
        guard canCreate, emptyPassword == asked else { return }
        encrypt(answered: .now)
    }

    /// `answered`: when the question about the empty password was, if it was asked.
    private func encrypt(answered: ContinuousClock.Instant? = nil) {
        failure = nil
        emptyPasswordInMaking = emptyPassword
        step = .encrypting
        let request = Request(name: trimmedName, password: password, keyFile: keyFileURL)
        let control = SaveControl()
        self.control = control
        let prepare = prepare
        // SwiftUI drops what is asked for while an alert still goes away: the system's dialog would never come.
        let notBefore = answered.map { $0 + pause }
        task = Task {
            let result = await control.value {
                let made = await prepare(request, control)
                if let notBefore { try? await Task.sleep(until: notBefore, clock: .continuous) }
                return made
            }
            // Stopped, by the user or by a lock: no file exists yet, nothing to say.
            guard let result, !control.isStopped else { return end(nil) }
            switch result {
            case .success(let made): offerPlaces(for: made, named: request.name)
            case .failure(let failure): end(failure)
            }
        }
    }

    private func offerPlaces(for made: Prepared, named name: String) {
        do throws(VaultStorageError) {
            temporaryFile = try NewVaultFolder.write(made.file, named: NewVaultFolder.fileName(for: name), in: folder)
        } catch {
            return end(.notPlaced(error))
        }
        prepared = made
        step = .choosingPlace
        isChoosingPlace = true
    }

    /// The dialog was cancelled: back to the sheet.
    func placeCancelled() { end(nil) }

    /// The dialog moved the file, or could not.
    func placed(_ result: Result<URL, any Error>) {
        switch result {
        case .failure(let error) where (error as? CocoaError)?.code == .userCancelled: placeCancelled()
        case .failure(let error): end(.notPlaced(VaultStorageError(error)))
        case .success(let url):
            landed(url)
            readBack(url)
        }
    }

    private func readBack(_ url: URL) {
        // Locked while the dialog was up: the key is gone, the file cannot be decrypted.
        guard let prepared else { return end(.unchecked) }
        discardTemporaryFile()
        step = .checking
        let control = SaveControl()
        self.control = control
        let check = check
        task = Task {
            let result = await control.value { await check(url, prepared, control) }
            guard let result else { return end(.unchecked) }
            switch result {
            // Locked, or stopped once the check had its answer.
            case .success where self.prepared == nil || control.isStopped: end(.unchecked)
            case .success(let vault):
                let made = Created(url: url, keyFile: keyFileURL, vault: vault, password: password)
                end(nil)
                clearFields()
                created(made)
            case .failure(let failure): end(failure)
            }
        }
    }

    /// Back to the sheet, with the reason if there is one.
    private func end(_ failure: Failure?) {
        discardTemporaryFile()
        prepared = nil
        control = nil
        step = .editing
        self.failure = failure
    }

    private func discardTemporaryFile() {
        if let temporaryFile { NewVaultFolder.remove(temporaryFile) }
        temporaryFile = nil
    }

    /// Cancel while something runs. The steps end at once, whatever a storage service does.
    /// A dialog that went away without an answer must not hold the sheet either.
    func stop() {
        if step == .choosingPlace, !isChoosingPlace { return placeCancelled() }
        control?.stop()
    }

    // MARK: Leaving

    /// A typed password, or the key: what a lock must drop.
    var holdsSecret: Bool { !password.isEmpty || !confirmation.isEmpty || prepared != nil }

    /// The app left the screen, or the sheet closed: nothing typed stays.
    func clearFields() {
        password = ""
        confirmation = ""
        wasSeen = false
        generatedBits = nil
        emptyPasswordQuestion = nil
    }

    /// The app locks: the key goes with the typed passwords, and what runs is stopped. A file already in its place stays
    /// there; the sheet says that it was not checked.
    func lock() {
        clearFields()
        prepared = nil
        stop()
    }
}

// MARK: - The app's own steps

extension CreateVaultModel {
    /// Reads the key file, then makes, encrypts and verifies the new vault, on a Dispatch queue (it blocks its thread).
    nonisolated static func prepareFile(_ request: Request, _ control: SaveControl) async -> Result<Prepared, Failure> {
        await prepareFile(request, control, settings: { $0 })
    }

    /// The same with other file settings than a new vault's own (tests: a light key derivation).
    nonisolated static func prepareFile(
        _ request: Request, _ control: SaveControl, settings: @escaping @Sendable (KDBXSaveSettings) -> KDBXSaveSettings
    ) async -> Result<Prepared, Failure> {
        var keyFile: KeyFile?
        if let url = request.keyFile {
            switch await UnlockModel.readKeyFile(url) {
            case .success(let read): keyFile = read
            case .failure(let error): return .failure(.keyFile(error))
            }
        }
        return await onQueue { [keyFile] in prepare(request, keyFile: keyFile, control, settings: settings) }
    }

    nonisolated private static func prepare(
        _ request: Request, keyFile: KeyFile?, _ control: SaveControl, settings: (KDBXSaveSettings) -> KDBXSaveSettings
    ) -> Result<Prepared, Failure> {
        let key: CompositeKey
        var database: Database
        do {
            key = try CompositeKey(forNewVault: request.password, keyFile: keyFile)
            database = try Database(newVaultNamed: request.name, now: KDBXTimestamp(.now))
        } catch {
            // The key always has a component; only the system's random source can fail here.
            return .failure(.engine(.serialization(.backendFailure)))
        }
        database.saveSettings = database.saveSettings.map(settings)
        let options = DatabaseOpener.options(shouldCancel: { control.isStopped })
        do throws(VaultCreateError) {
            let saving = KDBXSaveOptions(
                argon2MemoryCeilingBytes: options.argon2MemoryCeilingBytes, readBack: options, shouldCancel: options.shouldCancel)
            return .success(Prepared(file: try VaultCreator.prepare(database, key: key, options: saving), key: key))
        } catch {
            return .failure(.engine(error))
        }
    }

    /// Reads the file in its place under file coordination (ADR 0004), and decrypts it.
    nonisolated static func checkFile(
        _ url: URL, _ prepared: Prepared, _ control: SaveControl
    ) async -> Result<OpenedVault, Failure> {
        await onQueue {
            let file = CoordinatedVaultFile(url: url, presenter: nil, control: control)
            do throws(VaultCreateError) {
                let created = try VaultCreator.check(
                    prepared.file, in: file, key: prepared.key, options: DatabaseOpener.options(shouldCancel: { control.isStopped }))
                return .success(OpenedVault(
                    database: created.database,
                    saving: VaultSaveContext(key: prepared.key, openOptions: DatabaseOpener.options(), fingerprint: created.fingerprint)))
            } catch {
                return .failure(.engine(error))
            }
        }
    }

    /// Neither the main thread nor Swift's cooperative pool: a storage service can hold the thread.
    nonisolated private static func onQueue<Value: Sendable>(_ work: @escaping @Sendable () -> Value) async -> Value {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async { continuation.resume(returning: work()) }
        }
    }
}
