import AppKit
import SwiftUI

struct ModelsSettingsView: SettingsSearchPage {
    @Environment(\.prosodyPalette) private var palette
    @ObservedObject var model: AppModel
    @ObservedObject var preferences: ProsodyPreferences
    @State private var pendingDeletion: STTModelDescriptor?

    @State private var tinyChoice: SpeechModel

    private static let rows = (SpeechModel.standard + [.tinyASR]).map { model in
        SettingsControl<Self>.custom(
            "clippy.settings.model.\(model.rawValue)", model.descriptor.displayName,
            keywords: (model == .tinyASR ? ["Telegram", "language", "TinyASR"] + SpeechModel.tinyChoices.map(\.languageTitle) : model.descriptor.languages) + ["speech model", "install", "download", "remove", "delete", "storage"]
        ) { pane, _ in
            if model == .tinyASR {
                pane.tinySelector
            } else {
                pane.row(model)
            }
        }
    }

    private static let folder = SettingsControl<Self>.custom(
        "clippy.settings.model.folder", "Open Models Folder", keywords: ["Finder", "storage", "files"]
    ) { pane, entry in
        Button(entry.title, systemImage: "folder") {
            Task { await pane.model.revealModelsFolder() }
        }
        .help("Open the on-device speech model cache in Finder")
    }

    static var controlsForSearch: [SettingsSearchEntry] { rows.map(\.entry) + [folder.entry] }

    init(model: AppModel) {
        self.model = model
        self.preferences = model.preferences
        _tinyChoice = State(initialValue: model.selectedSpeechModel.tinyLanguage == nil ? .tinyASR : model.selectedSpeechModel)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsPageHeader(title: "Models")
            Text("Select an installed model for recordings, dictation, and audio files.")
                .font(.callout)
                .foregroundStyle(palette.secondary)
            SettingsCard {
                ForEach(Self.rows) { row in
                    if row.id != Self.rows.first?.id { SettingsDivider() }
                    row.render(in: self)
                }
            }
            HStack {
                Self.folder.render(in: self)
                Spacer()
                Text("Model storage: \(ByteCountFormatter.string(fromByteCount: model.modelStorageUsedBytes, countStyle: .file))")
                    .font(.caption).foregroundStyle(palette.secondary)
            }
        }
        .task { await model.refreshModelInventory() }
        .onChange(of: preferences.sttModelID) { _, id in
            if let model = SpeechModel(rawValue: id), model.tinyLanguage != nil { tinyChoice = model }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await model.refreshModelInventory() }
        }
        .alert("Delete \(pendingDeletion?.displayName ?? "model")?", isPresented: Binding(
            get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } }
        ), presenting: pendingDeletion) { descriptor in
            Button("Delete Model", role: .destructive) { Task { await model.removeModel(descriptor) } }
            Button("Cancel", role: .cancel) {}
        } message: { descriptor in
            Text(descriptor.engineID == .tinyASR
                 ? "This removes the shared language pack for all its languages. You can download it again."
                 : "Prosody will delete the downloaded model files. You can download the model again from this page.")
        }
    }

    private var tinySelector: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Picker("TinyASR language", selection: $tinyChoice) {
                    ForEach(SpeechModel.tinyChoices, id: \.rawValue) { choice in
                        Text(choice.languageTitle + (model.installedModelIDs.contains(choice.rawValue) ? " • Installed" : ""))
                            .tag(choice)
                    }
                }
                .help("Choose the spoken language. Languages in one pack share a download.")
                .disabled(model.modelDownloadingID != nil)
                Spacer()
            }.padding([.horizontal, .top], 16)
            if let pack = tinyChoice.tinyPack {
                let shared = SpeechModel.tinyChoices.filter { $0.tinyPack == pack }.map(\.languageTitle)
                Text("Pack: " + shared.joined(separator: ", "))
                    .font(.caption).foregroundStyle(palette.secondary).padding(.horizontal, 16)
            }
            row(tinyChoice)
        }
    }

    private func row(_ speechModel: SpeechModel) -> some View {
        let descriptor = speechModel.descriptor
        let installed = model.installedModelIDs.contains(descriptor.id)
        let canDelete = model.cachedModelIDs.contains(descriptor.id)
        let selected = preferences.sttModelID == descriptor.id
        let mode = descriptor.supportsStreaming ? "Live and after recording" : "After recording"
        return HStack(spacing: 14) {
            Image(systemName: "cpu").foregroundStyle(palette.accent).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(descriptor.displayName).font(.callout.weight(.medium))
                Text("\(descriptor.languages.joined(separator: ", ")) · \(mode) · \(descriptor.downloadSizeLabel)")
                    .font(.caption).foregroundStyle(palette.secondary)
            }
            Spacer()
            if model.modelDownloadingID == descriptor.id {
                ProgressView(value: model.modelDownloadProgress, total: 1)
                    .frame(width: 90)
                    .accessibilityLabel("Downloading \(descriptor.displayName)")
                Button("Cancel") { model.cancelModelDownload() }
                    .help("Cancel this model download")
            } else {
                if installed && selected {
                    Label("Selected", systemImage: "checkmark").foregroundStyle(palette.accent)
                } else if installed {
                    Button("Select") { Task { await model.selectSpeechModel(speechModel) } }
                        .help("Use \(descriptor.displayName) for new transcription")
                        .disabled(!model.canManageModelSelection)
                } else {
                    Button(canDelete ? "Repair" : "Download") { model.startModelDownload(speechModel) }
                        .help("Download the files for \(descriptor.displayName)")
                        .disabled(model.modelDownloadingID != nil)
                }
                if canDelete {
                    Button {
                        pendingDeletion = descriptor
                    } label: {
                        Image(systemName: "trash")
                    }
                    .accessibilityLabel("Delete \(descriptor.displayName)")
                    .help("Delete this model to free disk space")
                    .disabled(!model.canManageModelSelection || model.modelDownloadingID != nil)
                }
            }
        }
        .padding(16)
    }
}
