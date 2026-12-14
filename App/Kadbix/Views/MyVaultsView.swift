// SPDX-License-Identifier: MPL-2.0
import SwiftUI

/// "My Vaults" / « Mes coffres », the home screen (docs/DECISIONS.md ui.home): pinned vaults on top, the others by the
/// chosen sort, each with its place, dates, size and state; open, check, pin, hide, remove.
/// Shared view (ADR 0008): no iOS-only API outside `#if os(iOS)`.
struct MyVaultsView: View {
    @Bindable var vaults: VaultsModel
    /// Opens a vault (row tap) and starts a new one (the primary action).
    let open: (VaultRecord) -> Void
    let openNew: () -> Void
    let locate: (VaultRecord) -> Void

    @State private var generator: GeneratorModel?
    @State private var showsSettings = false
    /// The logo of the empty state follows Dynamic Type, as the symbol it replaced did (AGENTS.md §3.7).
    @ScaledMetric(relativeTo: .largeTitle) private var emptyLogoSize: CGFloat = 72

    var body: some View {
        List {
            if !vaults.library.pinned.isEmpty {
                Section("Pinned") {
                    ForEach(vaults.library.pinned) { row($0) }
                        .onMove { vaults.movePinned(from: $0, to: $1) }
                }
            }
            if !vaults.library.others.isEmpty {
                Section(vaults.library.pinned.isEmpty ? "Vaults" : "Other Vaults") {
                    ForEach(vaults.library.others) { row($0) }
                }
            }
        }
        .refreshable { await vaults.checkAll() }
        .onAppear { vaults.refreshBiometry() }
        .overlay {
            if vaults.library.pinned.isEmpty && vaults.library.others.isEmpty {
                ContentUnavailableView {
                    // The app's logo, not a generic key symbol (owner feedback, #116).
                    Label {
                        Text("No Vault Yet")
                    } icon: {
                        KadbixLogo(size: emptyLogoSize)
                    }
                } description: {
                    Text("Open a KeePass database (.kdbx) from Files. It will be listed here next time.")
                } actions: {
                    Button("Open Vault", action: openNew)
                        .kadbixPrimaryAction()
                }
            }
        }
        .navigationTitle("My Vaults")
        .sheet(item: $generator) { GeneratorView(model: $0, purpose: .copy) }
        .sheet(isPresented: $showsSettings) { SettingsView(version: .current) }
        .toolbar {
            // Settings on the leading edge, apart from the three vault actions (#198).
            ToolbarItem(placement: .navigation) {
                Button { showsSettings = true } label: { ToolbarIcon(title: "Settings", symbol: .settings) }
            }
            // Three visible buttons, larger, none in a "…" overflow menu (owner feedback F9, #131): sort, Files,
            // generator. `.imageScale` and `.controlSize` leave a toolbar glyph unchanged; a font on the image is
            // honoured (measured per glyph on an iPhone 17 Pro Max: about +27 %, folder 59 → 75 px; PR #141).
            ToolbarItemGroup(placement: .primaryAction) {
                Menu {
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
                } label: {
                    ToolbarIcon(title: "Sort", symbol: .sort)
                }
                Button(action: openNew) { ToolbarIcon(title: "Open Vault", symbol: .openVault) }
                Button { generator = GeneratorModel() } label: { ToolbarIcon(title: "Generator", symbol: .generator) }
            }
        }
    }

    private func row(_ record: VaultRecord) -> some View {
        Button {
            if case .unreachable = vaults.reachability[record.id] { locate(record) } else { open(record) }
        } label: {
            VaultRow(record: record, state: vaults.reachability[record.id], checking: vaults.checking.contains(record.id))
        }
        // The default style in a List: the whole cell responds, margins included (#109; a plain button only hits
        // what its label draws). The text colour goes on the button, not on its label, where the tint would win
        // (brand.colors: never yellow text on a light background; review round 2).
        .foregroundStyle(.primary)
        .swipeActions(edge: .leading) {
            pinButton(record)
        }
        .swipeActions(edge: .trailing) {
            Button("Remove", systemImage: KadbixSymbol.remove.name, role: .destructive) { vaults.remove(record.id) }
            hideButton(record)
        }
        .contextMenu {
            Button("Check", systemImage: KadbixSymbol.check.name) { Task { await vaults.check(record.id) } }
            pinButton(record)
            hideButton(record)
            Button("Locate…", systemImage: KadbixSymbol.locate.name) { locate(record) }
            biometricsButton(record)
            Divider()
            Button("Remove from List", systemImage: KadbixSymbol.remove.name, role: .destructive) { vaults.remove(record.id) }
        }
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

/// A toolbar symbol drawn larger than the bar's default (owner feedback F9, #131), still a Dynamic Type style, with
/// its title for VoiceOver.
struct ToolbarIcon: View {
    /// The text style the symbol takes: the bar honours a font on the image, not `.imageScale` (measured, PR #141).
    static let font = Font.title2

    let title: LocalizedStringKey
    let symbol: KadbixSymbol

    var body: some View {
        symbol.image
            .font(Self.font)
            .accessibilityLabel(Text(title))
    }
}
