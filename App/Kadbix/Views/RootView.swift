// SPDX-License-Identifier: MPL-2.0
import SwiftUI
import UniformTypeIdentifiers

/// First screen: pick a database in the Files app, unlock it, list its groups and entries.
/// Shared view (ADR 0008): no iOS-only API outside `#if os(iOS)`.
struct RootView: View {
    @State private var model = UnlockModel()
    @State private var isImporting = false

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(title)
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Open Database", systemImage: KadbixSymbol.openDatabase.name) { isImporting = true }
                    }
                    if case .opened = model.phase {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Lock", systemImage: KadbixSymbol.lock.name) { model.lock() }
                        }
                    }
                }
        }
        // KDBX has no system UTType: any file (ADR 0004), the engine checks the signature.
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.item]) { result in
            if case .success(let url) = result { model.choose(url) }
        }
    }

    private var title: String {
        if case .opened(let outline) = model.phase { return outline.name }
        return model.fileURL?.deletingPathExtension().lastPathComponent ?? "Kadbix"
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .noFile:
            ContentUnavailableView {
                Label("No Database", systemImage: KadbixSymbol.noDatabase.name)
            } description: {
                Text("Open a KeePass database (.kdbx) from Files.")
            } actions: {
                Button("Open Database") { isImporting = true }
                    .kadbixPrimaryAction()
            }
        case .locked, .opening, .failed:
            UnlockView(model: model)
        case .opened(let outline):
            DatabaseOutlineView(outline: outline)
        }
    }
}

#Preview {
    RootView()
}
