import SwiftUI

/// Downloading is optional. Use the same manager, selection and cancellation as Settings.
struct SetupModelsView: View {
    @Environment(\.prosodyPalette) private var palette
    @ObservedObject var model: AppModel
    @ObservedObject var preferences: ProsodyPreferences
    @Binding var choice: SpeechModel
    @Binding var language: SpeechModel
    @Binding var ready: Bool
    private var selected: SpeechModel { choice == .tinyASR ? language : choice }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Download a model now or choose one later in Settings → Models.")
            Picker("Model", selection: $choice) {
                Text("TinyASR").tag(SpeechModel.tinyASR)
                ForEach(SpeechModel.standard, id: \.rawValue) { speech in
                    Text(speech.descriptor.displayName).tag(speech)
                }
            }.disabled(!ready || model.modelDownloadingID != nil)
            if choice == .tinyASR {
                Picker("Spoken language", selection: $language) {
                    ForEach(SpeechModel.tinyChoices, id: \.rawValue) { speech in
                        Text(speech.languageTitle).tag(speech)
                    }
                }.disabled(!ready || model.modelDownloadingID != nil)
                Text("Choose the language you'll speak. TinyASR won't switch languages during a recording.")
                    .font(.callout).foregroundStyle(palette.secondary)
            }
            let descriptor = selected.descriptor
            let installed = model.installedModelIDs.contains(selected.rawValue)
            VStack(alignment: .leading, spacing: 10) {
                Text(descriptor.supportsStreaming ? "Live and recorded audio" : "Transcribes after recording")
                if let id = model.modelDownloadingID {
                    Text("Downloading \(SpeechModel(rawValue: id)?.descriptor.displayName ?? "speech model")")
                    ProgressView(value: model.modelDownloadProgress, total: 1)
                    Button("Cancel Download") { model.cancelModelDownload() }
                } else if !ready {
                    ProgressView().controlSize(.small)
                } else if installed && preferences.sttModelID == selected.rawValue {
                    Label("Ready to use", systemImage: "checkmark.circle")
                } else if installed {
                    Button("Use This Model") { Task { await model.selectSpeechModel(selected) } }
                        .disabled(!model.canManageModelSelection)
                } else {
                    Button("Download (\(descriptor.downloadSizeLabel))") { model.startModelDownload(selected) }
                        .disabled(!model.canManageModelSelection)
                        .accessibilityIdentifier("clippy.first-run.download")
                }
            }.frame(maxWidth: .infinity, alignment: .leading).prosodyPanel(padding: 16)
            if let error = model.userFacingError { Text(error.message).foregroundStyle(.red).textSelection(.enabled) }
        }
        .task {
            guard !ready else { return }
            await model.refreshModelInventory()
            guard !Task.isCancelled else { return }
            let current = model.modelDownloadingID.flatMap(SpeechModel.init(rawValue:)) ?? model.selectedSpeechModel
            if model.modelDownloadingID != nil || model.installedModelIDs.contains(current.rawValue) {
                if current.tinyLanguage != nil { language = current; choice = .tinyASR }
                else { choice = current }
            }
            ready = true
        }
    }
}
