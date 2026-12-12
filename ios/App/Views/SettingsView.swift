import SwiftUI
import UniformTypeIdentifiers
import BestCardEngine
import CardPickerCore

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(ImportController.self) private var importer
    @State private var showImporter = false
    @State private var confirmClear = false
    @State private var confirmRemoveAll = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Offline mode", isOn: Binding(get: { model.data.offlineMode }, set: { v in model.update { $0.offlineMode = v } }))
                        .accessibilityIdentifier("offlineToggle")
                } footer: {
                    Text("Apple Maps lookups send your location to Apple. Offline mode turns them off; the category grid, store search and saved places still work.")
                }
                Section {
                    Toggle("Cash back wins ties", isOn: Binding(get: { model.data.preferCashOnTie }, set: { v in model.update { $0.preferCashOnTie = v } }))
                } footer: {
                    Text("Used when a cash back card and a points card are worth the same cents per dollar. On: cash back wins. Off: points win.")
                }
                Section("Point values (cents)") {
                    ForEach(model.data.cardsFile.pointValuesCents.keys.sorted(), id: \.self) { key in
                        NumberField(title: Format.currency(key, catalog: model.catalog), value: Binding(
                            get: { model.data.cardsFile.pointValuesCents[key] ?? 0 },
                            set: { v in model.update { $0.cardsFile.pointValuesCents[key] = v } }))
                    }
                }
                Section {
                    Button("Import cards.json…") { showImporter = true }
                        .accessibilityIdentifier("importCards")
                    ShareLink(item: CardsExport(model: model), preview: SharePreview("cards.json", icon: Self.exportIcon)) {
                        Text("Export cards.json")
                    }
                    // Each confirmation sits on the button that asks for it.
                    Button("Remove all cards", role: .destructive) { confirmRemoveAll = true }
                        .disabled(model.data.cardsFile.cards.isEmpty)
                        // An alert, not a popover: at large text sizes the popover broke words mid-word.
                        .alert("Remove all your cards?", isPresented: $confirmRemoveAll) {
                            Button("Remove all cards", role: .destructive) { model.removeAllCards() }
                            Button("Cancel", role: .cancel) {}
                        } message: { Text("You can undo this for a few seconds.") }
                        .accessibilityIdentifier("removeAllCards")
                } header: { Text("Card rules") } footer: {
                    Text("Export cards.json to keep a copy or to move your cards to another iPhone, then open the file there with Import cards.json. Card catalog from \(Catalog.dateText(model.catalog.updated)).")
                }
                Section {
                    Button("Clear all data", role: .destructive) { confirmClear = true }
                        .alert("Clear all data?", isPresented: $confirmClear) {
                            Button("Clear all data", role: .destructive) { model.clearAllData() }
                            Button("Cancel", role: .cancel) {}
                        } message: { Text("This can't be undone.") }
                } footer: {
                    Text("Deletes your cards, saved places, per-place categories and cap toggles from this phone. Nothing is stored anywhere else: no account, no iCloud sync, no analytics.")
                }
                Section {
                    NavigationLink("About Card Picker") { AboutView() }
                        .accessibilityIdentifier("aboutLink")
                }
                if let error = model.saveError {
                    Section { Text(error).foregroundStyle(.red) }
                }
            }
            .keyboardDoneButton()
            .navigationTitle("Settings")
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.json]) { result in
                switch result {
                case .success(let url): importer.load(from: url)
                case .failure(let e): importer.error = e.localizedDescription
                }
            }
        }
    }

    /// The icon beside "cards.json" in the share sheet. A plain
    /// `Image(systemName:)` comes out blank there, a bare symbol is cropped and
    /// turned black, and no icon shows a placeholder grid. So the symbol is
    /// drawn once, in blue, in the middle of a padded square.
    private static let exportIcon: Image = {
        let config = UIImage.SymbolConfiguration(pointSize: 56)
        guard let symbol = UIImage(systemName: "doc.text", withConfiguration: config)?
            .withTintColor(.systemBlue, renderingMode: .alwaysOriginal) else {
            return Image(systemName: "doc.text")
        }
        let side: CGFloat = 120
        let icon = UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { _ in
            symbol.draw(at: CGPoint(x: (side - symbol.size.width) / 2, y: (side - symbol.size.height) / 2))
        }
        return Image(uiImage: icon)
    }()
}

/// cards.json for the share sheet, in the same schema the extension reads.
struct CardsExport: Transferable {
    let data: Data

    @MainActor
    init(model: AppModel) {
        data = (try? model.exportCardsData()) ?? Data()
    }

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .json) { export in
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("cards.json")
            try export.data.write(to: url, options: .atomic)
            return SentTransferredFile(url)
        }
    }
}
