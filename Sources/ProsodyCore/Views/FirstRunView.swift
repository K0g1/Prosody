import SwiftUI

/// A nonmodal guide: navigating or closing it never grants access, starts a
/// download, or changes a preference. Explicit choices take effect immediately.
public struct FirstRunView: View {
    @Environment(\.prosodyPalette) private var palette
    @ObservedObject public var model: AppModel
    @ObservedObject private var preferences: ProsodyPreferences
    @ObservedObject private var updates: SoftwareUpdates
    public let finish: () -> Void
    @State private var step = Step.welcome
    @State private var modelChoice = SpeechModel.tinyASR
    @State private var tinyLanguage = SpeechModel.tinyASR
    @State private var modelInventoryReady = false
    @AccessibilityFocusState private var focusedHeading: Step?

    private enum Step: Int, CaseIterable {
        case welcome = 1, permissions, models, updates

        var title: String {
            switch self {
            case .welcome: "Welcome to Prosody"
            case .permissions: "Recording permissions"
            case .models: "Speech model"
            case .updates: "Software updates"
            }
        }
    }

    public init(model: AppModel, finish: @escaping () -> Void = {}) {
        self.model = model
        self.preferences = model.preferences
        self.updates = model.softwareUpdates
        self.finish = finish
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 16) {
                ProsodyLogoView(size: 52, prominent: true).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Step \(step.rawValue) of \(Step.allCases.count)")
                        .font(.subheadline).foregroundStyle(palette.secondary)
                    Text(step.title)
                        .font(.title.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityFocused($focusedHeading, equals: step)
                        .accessibilityLabel("Step \(step.rawValue) of \(Step.allCases.count): \(step.title)")
                }
                Spacer()
            }
            .padding(.horizontal, 28).padding(.vertical, 20)
            ProgressView(value: Double(step.rawValue), total: Double(Step.allCases.count))
                .progressViewStyle(.linear).accessibilityHidden(true)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    switch step {
                    case .welcome: welcome
                    case .permissions: SetupPermissionsView(model: model, preferences: preferences)
                    case .models:
                        SetupModelsView(model: model, preferences: preferences, choice: $modelChoice,
                                        language: $tinyLanguage, ready: $modelInventoryReady)
                    case .updates: updateChoice
                    }
                }
                .frame(maxWidth: 640, alignment: .leading)
                .padding(.horizontal, 28).padding(.vertical, 20)
            }
            .id(step)
            Divider()
            HStack(spacing: 12) {
                if step != .updates {
                    Button("Skip Setup", action: finish)
                        .keyboardShortcut(.cancelAction)
                        .accessibilityIdentifier("clippy.first-run.skip")
                }
                Spacer()
                if let previous = Step(rawValue: step.rawValue - 1) {
                    Button("Back") { step = previous }
                        .keyboardShortcut("[", modifiers: .command)
                        .accessibilityIdentifier("clippy.first-run.back")
                }
                Button(step == .updates ? "Done" : "Continue") {
                    if let next = Step(rawValue: step.rawValue + 1) { step = next }
                    else { finish() }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("clippy.first-run.setup")
            }
            .controlSize(.large)
            .padding(.horizontal, 28).padding(.vertical, 16)
        }
        .buttonStyle(.bordered)
        .onExitCommand(perform: finish)
        .onChange(of: step) { _, page in focusedHeading = page }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("clippy.first-run")
    }

    private var welcome: some View {
        Group {
            Text("Click Prosody in the menu bar to open the recorder. Speech recognition runs on this Mac.")
            VStack(alignment: .leading, spacing: 18) {
                tip("menubar.rectangle", "Record a conversation",
                    "Press \(preferences.globalShortcut) to start or pause. Choose Finish in the recorder to save your transcript.")
                tip("waveform", "Dictate into another app",
                    "\(preferences.dictationActivation == .hold ? "Hold" : "Press") \(preferences.dictationShortcut.rawValue) in a text field. Dictation needs Microphone and Accessibility access.")
                tip("doc.badge.plus", "Transcribe an audio file",
                    "Right-click the menu bar icon and choose Transcribe Audio Files. No capture permissions are needed.")
            }
            .padding(6).frame(maxWidth: .infinity, alignment: .leading).prosodyPanel()
            Text("You can skip setup and reopen it in Settings → General.")
                .font(.callout).foregroundStyle(palette.secondary)
        }
    }

    private func tip(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: symbol).frame(width: 22).foregroundStyle(palette.accent).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(detail).font(.callout).foregroundStyle(palette.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var updateChoice: some View {
        Group {
            VStack(alignment: .leading, spacing: 8) {
                Toggle("Check for updates automatically", isOn: $preferences.checkForUpdates)
                    .toggleStyle(.checkbox)
                    .disabled(updates.status == .unavailable)
                    .accessibilityIdentifier("clippy.first-run.automatic-update-checks")
                Text(updates.status == .unavailable ? updates.feedback :
                     "Prosody asks before installing an update.")
                    .font(.callout).foregroundStyle(palette.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading).prosodyPanel(padding: 16)
            Text("Open Settings → General to check manually or change this choice.")
            if model.modelDownloadingID != nil {
                tip("arrow.down.circle", "Your download will continue", "Follow its progress in Settings → Models.")
            } else if !model.installedModelIDs.contains(preferences.sttModelID) {
                tip("shippingbox", "Before you transcribe", "Download a speech model in Settings → Models.")
            }
        }
    }
}
