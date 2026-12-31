import Foundation

/// Setup is a normal app window, never part of an automated or permission-only launch.
enum FirstRunSetup {
    static func isInteractive(demoMode: Bool, arguments: [String], environment: [String: String]) -> Bool {
        guard !demoMode, environment["XCTestConfigurationFilePath"] == nil,
              environment["PROSODY_SHOW_CONTROLS"] != "1", environment["CLIPPY_SHOW_CONTROLS"] != "1" else { return false }
        return !arguments.contains {
            $0 == "--request-permissions" || $0 == "--show-controls" || $0 == "--demo"
                || ($0.hasPrefix("--") && $0.contains("-fixture"))
        }
    }

    @MainActor
    static func claimIfInteractive(
        demoMode: Bool, arguments: [String], environment: [String: String], preferences: ProsodyPreferences,
        supportRoot: URL, sparkleDefaults: UserDefaults = .standard, outputRoot: URL? = nil
    ) -> Bool {
        guard isInteractive(demoMode: demoMode, arguments: arguments, environment: environment) else { return false }
        return preferences.claimFirstRun(supportRoot: supportRoot, sparkleDefaults: sparkleDefaults, outputRoot: outputRoot)
    }
}

extension AppModel {
    var isInteractiveLaunch: Bool {
        let process = ProcessInfo.processInfo
        return FirstRunSetup.isInteractive(demoMode: demoMode, arguments: process.arguments, environment: process.environment)
    }
}
