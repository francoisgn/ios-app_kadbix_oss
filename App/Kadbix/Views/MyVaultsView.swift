// SPDX-License-Identifier: MPL-2.0
import SwiftUI

/// "My Vaults" / « Mes coffres », the home screen (docs/DECISIONS.md ui.home): pinned vaults on top, the others by the
/// chosen sort, each with its place, dates, size and state; open, check, pin, hide, remove. The vault left unlocked says
/// so on its row, with a Lock button (docs/DECISIONS.md ui.vault_back).
/// Shared view (ADR 0008): no iOS-only API outside `#if os(iOS)`.
struct MyVaultsView: View {
    @Bindable var vaults: VaultsModel
    /// The row of the vault that is unlocked now, if any.
    let unlocked: VaultRecord.ID?
    /// Another window has this vault open.
    var isOpenElsewhere: (VaultRecord.ID) -> Bool = { _ in false }
    /// Opens a vault (row tap) and starts a new one (the primary action).
    let open: (VaultRecord) -> Void
    let openNew: () -> Void
    /// Creates a vault (LOT-043).
    let createNew: () -> Void
    let locate: (VaultRecord) -> Void
    /// Locks the unlocked vault.
    let lock: () -> Void
    /// Removes a vault from the list; the session does it, as the unlocked one locks with its row.
    let remove: (VaultRecord.ID) -> Void
    /// What's New and Languages, opened over this screen; nil: none (a test of something else).
    var launch: LaunchWindowsPresentation.Host?

    @State private var generator: GeneratorModel?
    @State private var showsSettings = false
    /// The logo of the empty state follows Dynamic Type, as the symbol it replaced did (AGENTS.md §3.7).
    @ScaledMetric(relativeTo: .largeTitle) private var emptyLogoSize: CGFloat = 72

    var body: some View {
        let pinned = vaults.library.pinned(keeping: unlocked)
        let others = vaults.library.others(keeping: unlocked)
        List {
            if !pinned.isEmpty {
                Section("Pinned") {
                    ForEach(pinned) { row($0) }
                        .onMove { vaults.movePinned(from: $0, to: $1, keeping: unlocked) }
                }
            }
            if !others.isEmpty {
                Section(pinned.isEmpty ? "Vaults" : "Other Vaults") {
                    ForEach(others) { row($0) }
                }
            }
            if !pinned.isEmpty || !others.isEmpty {
                Section {
                    // In the list, not a fifth button in the toolbar (#131, #193). Label colour, symbol included:
                    // never the yellow tint as text (brand.colors; `VaultRowColourTests` renders it).
                    Button("New Vault…", systemImage: KadbixSymbol.add.name, action: createNew)
                        .foregroundStyle(.primary)
                        .listItemTint(.primary)
                }
            }
        }
        .refreshable { await vaults.checkAll() }
        .onAppear { vaults.refreshBiometry() }
        .overlay {
            if pinned.isEmpty && others.isEmpty {
                ContentUnavailableView {
                    // The app's logo, not a generic key symbol (owner feedback, #116).
                    Label {
                        Text("No Vault Yet")
                    } icon: {
                        KadbixLogo(size: emptyLogoSize)
                    }
                } description: {
                    Text("Open a KeePass database (.kdbx) from Files, or create a new vault. It will be listed here next time.")
                } actions: {
                    Button("Open Vault", action: openNew)
                        .kadbixPrimaryAction()
                    Button("New Vault…", action: createNew)
                        .buttonStyle(.bordered)
                        .foregroundStyle(.primary)
                }
            }
        }
        .navigationTitle("My Vaults")
        // Held by its own sheets too: a launch window asked for then takes their place under the user's eyes.
        .modifier(LaunchWindowsPresentation(host: launch, isBusy: { showsSettings || generator != nil }))
        .sheet(item: $generator) { GeneratorView(model: $0, purpose: .copy) }
        .sheet(isPresented: $showsSettings) { SettingsView(version: .current) }
        .toolbar {
            // Four visible buttons, none in a "…" overflow menu (owner feedback F9, #131, #193): sort, Files, generator
            // and Settings (#198). Each at the bar's own symbol size, like every toolbar of the app (owner decision, #222).
            ToolbarItemGroup(placement: .primaryAction) {
                Menu("Sort", systemImage: KadbixSymbol.sort.name) {
                    Picker("Sort", selection: Binding(get: { vaults.library.sort }, set: { vaults.setSort($0) })) {
                        Text("Last Opened").tag(VaultSort.lastOpened)
                        Text("Name").tag(VaultSort.name)
                        Text("Last Modified").tag(VaultSort.lastModified)
                        Text("Size").tag(VaultSort.size)
                    }
                    Toggle(
                        "Show Hidden Vaults",
                        systemImage: KadbixSymbol.show.name,
                        isOn: Binding(get: { vaults.library.showHidden }, set: { vaults.setShowHidden($0) }))
                }
                Button("Open Vault", systemImage: KadbixSymbol.openVault.name, action: openNew)
                Button("Generator", systemImage: KadbixSymbol.generator.name) { generator = GeneratorModel() }
                Button("Settings", systemImage: KadbixSymbol.settings.name) { showsSettings = true }
            }
        }
    }

    @ViewBuilder private func row(_ record: VaultRecord) -> some View {
        let isUnlocked = record.id == unlocked
        VStack(alignment: .leading) {
            openButton(record, isUnlocked: isUnlocked)
            if isUnlocked {
                // On a line of its own: its whole title fits in every language and at every text size. Plain text colour:
                // the yellow tint is never text on a light background (brand.colors).
                Button("Lock", systemImage: KadbixSymbol.lock.name, action: lock)
                    .buttonStyle(.bordered)
                    .foregroundStyle(.primary)
                    .labelStyle(.titleAndIcon)
                    .controlSize(.large)
            }
        }
        .swipeActions(edge: .leading) {
            pinButton(record)
        }
        .swipeActions(edge: .trailing) {
            // No destructive role: the system would take the row away before the question about its backups is answered.
            Button("Remove", systemImage: KadbixSymbol.remove.name) { remove(record.id) }
                .tint(SwipeTint.delete)
            hideButton(record)
        }
        .contextMenu {
            if isUnlocked { Button("Lock", systemImage: KadbixSymbol.lock.name, action: lock) }
            Button("Check", systemImage: KadbixSymbol.check.name) { Task { await vaults.check(record.id) } }
            pinButton(record)
            hideButton(record)
            Button("Locate…", systemImage: KadbixSymbol.locate.name) { locate(record) }
            biometricsButton(record)
            Divider()
            Button("Remove from List", systemImage: KadbixSymbol.remove.name, role: .destructive) { remove(record.id) }
        }
    }

    private func openButton(_ record: VaultRecord, isUnlocked: Bool) -> some View {
        Button {
            open(record)
        } label: {
            VaultRow(
                record: record, state: vaults.reachability[record.id], checking: vaults.checking.contains(record.id),
                isUnlocked: isUnlocked, isOpenElsewhere: isOpenElsewhere(record.id))
        }
        // The default style in a List: the whole cell responds, margins included (#109; a plain button only hits
        // what its label draws). The text colour goes on the button, not on its label, where the tint would win
        // (brand.colors: never yellow text on a light background; review round 2).
        .foregroundStyle(.primary)
    }

    @ViewBuilder private func pinButton(_ record: VaultRecord) -> some View {
        if record.pinOrder == nil {
            Button("Pin", systemImage: KadbixSymbol.pin.name) { vaults.pin(record.id) }
        } else {
            Button("Unpin", systemImage: KadbixSymbol.unpin.name) { vaults.unpin(record.id) }
        }
    }

    /// Opt out of biometric unlock, or opt back in (offered again after the next unlock with the password).
    @ViewBuilder private func biometricsButton(_ record: VaultRecord) -> some View {
        switch (record.biometrics, vaults.biometryKind) {
        case (.enabled, let kind?):
            Button(String(localized: "Stop Using \(kind.name)"), systemImage: KadbixSymbol.biometry(kind).name) {
                vaults.declineBiometrics(for: record.id)
            }
        case (.enabled, nil):
            // Opting out stays possible while biometry is unavailable (locked out, turned off): review of #121, S4.
            Button("Stop Biometric Unlock", systemImage: KadbixSymbol.remove.name) {
                vaults.declineBiometrics(for: record.id)
            }
        case (.declined, let kind?):
            Button(String(localized: "Offer \(kind.name) Next Time"), systemImage: KadbixSymbol.biometry(kind).name) {
                vaults.resetBiometrics(for: record.id)
            }
        case (.declined, nil), (nil, _):
            EmptyView()
        }
    }

    @ViewBuilder private func hideButton(_ record: VaultRecord) -> some View {
        if record.isHidden {
            Button("Show", systemImage: KadbixSymbol.show.name) { vaults.setHidden(false, record.id) }
        } else {
            Button("Hide", systemImage: KadbixSymbol.hide.name) { vaults.setHidden(true, record.id) }
        }
    }
}

/// One vault: storage, name, place, dates, size, state (the check mark once checked).
struct VaultRow: View {
    /// Modified, opened and size: the least important text of a row, so the smallest (owner feedback, #144); still
    /// `.secondary` and a Dynamic Type style.
    static let metadataFont = Font.caption2

    let record: VaultRecord
    let state: VaultReachability?
    let checking: Bool
    var isUnlocked = false
    var isOpenElsewhere = false

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                // Largest text sizes: the symbols on one line, the text below at full width (no squeezed column).
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 12) {
                        storage
                        marks
                        Spacer(minLength: 8)
                        badge
                    }
                    Text(record.name).font(.headline)
                    details
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    storage
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(record.name).font(.headline).lineLimit(2)
                            marks
                        }
                        details
                    }
                    Spacer(minLength: 8)
                    badge
                }
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    private var storage: some View {
        Image(systemName: KadbixSymbol.storage(isCloud: record.isCloud).name)
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
    }

    @ViewBuilder private var marks: some View {
        if record.pinOrder != nil {
            Image(systemName: KadbixSymbol.pin.name).font(.caption).foregroundStyle(.secondary)
                .accessibilityLabel(Text("Pinned vault"))
        }
        if record.isHidden {
            Image(systemName: KadbixSymbol.hide.name).font(.caption).foregroundStyle(.secondary)
                .accessibilityLabel(Text("Hidden vault"))
        }
    }

    @ViewBuilder private var details: some View {
        if isUnlocked {
            // In words, with a symbol: read by VoiceOver with the row, and never colour alone.
            HStack(spacing: 4) {
                Image(systemName: KadbixSymbol.unlocked.name).accessibilityHidden(true)
                Text("Unlocked")
            }
            .font(.subheadline.weight(.semibold))
        }
        if isOpenElsewhere {
            Text("Open in another window").font(.subheadline.weight(.semibold))
        }
        if let location = record.location {
            Text(location).font(.subheadline).foregroundStyle(.secondary).lineLimit(typeSize.isAccessibilitySize ? nil : 1)
        }
        // One line when it fits, stacked otherwise.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 4) { modified; if record.lastModified != nil && record.fileSize != nil { dot }; size }
            VStack(alignment: .leading, spacing: 2) { modified; size }
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(Self.metadataFont).foregroundStyle(.secondary)
        if let opened = record.lastOpened {
            Text("Opened \(opened, format: .relative(presentation: .named))")
                .font(Self.metadataFont).foregroundStyle(.secondary)
        }
        if case .unreachable(let reason) = state, !checking {
            // The reason in words, not only the symbol: colour and shape never carry it alone.
            Text(reason.message).font(.caption.weight(.medium)).foregroundStyle(.primary)
        }
    }

    @ViewBuilder private var modified: some View {
        if let modified = record.lastModified {
            Text("Modified \(modified, format: .relative(presentation: .named))")
        }
    }

    @ViewBuilder private var size: some View {
        if let size = record.fileSize {
            Text(size, format: .byteCount(style: .file))
        }
    }

    private var dot: some View {
        Text(verbatim: "·").accessibilityHidden(true)
    }

    @ViewBuilder private var badge: some View {
        if checking {
            ProgressView().accessibilityLabel(Text("Checking"))
        } else {
            switch state {
            case .available:
                Image(systemName: KadbixSymbol.available.name).foregroundStyle(.green)
                    .accessibilityLabel(Text("Available"))
            case .inCloud:
                Image(systemName: KadbixSymbol.inCloud.name).foregroundStyle(.secondary)
                    .accessibilityLabel(Text("In iCloud, downloads when opened"))
            case .unreachable:
                // The reason is already a line of the row's text: VoiceOver reads it once.
                Image(systemName: KadbixSymbol.warning.name).foregroundStyle(.orange)
                    .accessibilityHidden(true)
            case .unknown, .none:
                EmptyView()
            }
        }
    }
}

extension VaultReachability.UnreachableReason {
    /// What the user is told.
    var message: LocalizedStringKey {
        switch self {
        case .notFound: "Not found: moved, renamed or deleted"
        case .noPermission: "Access refused: open it again from Files"
        case .timedOut: "The storage provider did not answer"
        }
    }
}
