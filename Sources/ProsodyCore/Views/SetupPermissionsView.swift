import AppKit
import SwiftUI

struct SetupPermissionsView: View {
    @Environment(\.prosodyPalette) private var palette
    @ObservedObject var model: AppModel
    @ObservedObject var preferences: ProsodyPreferences
    @State private var granted: Set<Permission> = []
    @State private var requested: Set<Permission> = []
    @State private var requesting: Permission?

    private enum Permission: String {
        case microphone = "Microphone"
        case system = "ScreenCapture"
        case accessibility = "Accessibility"
    }

    var body: some View {
        Group {
            Picker("Recording source", selection: $preferences.captureMode) {
                ForEach(CaptureMode.allCases) { Text($0.displayName).tag($0) }
            }
            .pickerStyle(.segmented)
            .disabled(!model.canBrowseSessions)
            .accessibilityIdentifier("clippy.first-run.source")
            Text("Grant only the permissions you need. Setup won't start a recording.")
            SettingsCard {
                permission(.microphone, title: "Microphone",
                           detail: preferences.captureMode.sources.contains(.microphone)
                            ? "For your voice in recordings and dictation." : "Optional for dictation. Not used by this recording source.")
                SettingsDivider()
                permission(.system, title: "System audio",
                           detail: preferences.captureMode.sources.contains(.system)
                            ? "macOS calls this Screen & System Audio Recording. Prosody captures audio, not video."
                            : "Not needed for microphone-only recordings.")
                SettingsDivider()
                permission(.accessibility, title: "Accessibility",
                           detail: "Only for the dictation shortcut and inserting text into other apps.")
            }
            HStack {
                Text(requested.isSubset(of: granted)
                     ? "Manage access in System Settings → Privacy & Security."
                     : "Allow Prosody in System Settings → Privacy & Security. macOS may ask you to reopen Prosody.")
                    .foregroundStyle(palette.secondary).font(.callout)
                Spacer()
                Button("Check Again", action: refresh).disabled(requesting != nil)
            }
        }
        .onAppear(perform: refresh)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refresh() }
    }

    private func permission(_ permission: Permission, title: String, detail: String) -> some View {
        let openSettings = requested.contains(permission)
        let id = "clippy.first-run.permission.\(permission.rawValue)"
        return SettingsRow(title: title, detail: detail, accessibilityID: id) {
            if granted.contains(permission) {
                Label("Allowed", systemImage: "checkmark.circle").foregroundStyle(palette.accent)
                    .accessibilityLabel("\(title) allowed")
            } else {
                Button(requesting == permission ? "Requesting…" : openSettings ? "Open Settings…" : "Allow…") {
                    if openSettings {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_\(permission.rawValue)") {
                            NSWorkspace.shared.open(url)
                        }
                    } else {
                        request(permission)
                    }
                }
                .disabled(requesting != nil || !model.canBrowseSessions || !model.isInteractiveLaunch)
                .accessibilityLabel(openSettings ? "Open System Settings for \(title)" : "Allow \(title)")
                .accessibilityHint(detail)
                .accessibilityIdentifier(id + ".request")
            }
        }
    }

    private func refresh() {
        guard model.isInteractiveLaunch else { return }
        var allowed: Set<Permission> = []
        if MicrophonePermission.isGranted { allowed.insert(.microphone) }
        if CGPreflightScreenCaptureAccess() { allowed.insert(.system) }
        model.dictation.configureShortcut()
        if model.dictation.accessibilityGranted { allowed.insert(.accessibility) }
        granted = allowed
    }

    private func request(_ permission: Permission) {
        guard model.isInteractiveLaunch, model.canBrowseSessions, requesting == nil else { return }
        requesting = permission
        Task { @MainActor in
            switch permission {
            case .microphone: _ = await MicrophonePermission.requestIfNeeded()
            case .system: _ = ScreenCaptureCoordinator.requestSystemAudioPermission()
            case .accessibility: model.dictation.configureShortcut(requestPermission: true)
            }
            requested.insert(permission)
            requesting = nil
            refresh()
        }
    }
}
