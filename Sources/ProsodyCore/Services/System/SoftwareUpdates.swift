import Combine
import Foundation
import Sparkle

enum SoftwareUpdateStatus: Equatable {
    case unavailable, idle, checking, available, noUpdate, cancelled, moveToApplications, failed, deferred, installing

    static func finished(error: (any Error)?) -> Self {
        // A nil error can also mean the user dismissed or skipped an available release.
        guard let error = error as NSError? else { return .idle }
        guard error.domain == SUSparkleErrorDomain, let code = Int32(exactly: error.code) else { return .failed }
        switch SUError(rawValue: code) {
        case .noUpdateError: return .noUpdate
        case .installationCanceledError: return .cancelled
        case .runningFromDiskImageError, .runningTranslocated: return .moveToApplications
        default: return .failed
        }
    }

    func feedback(canRelaunch: Bool, lastCheck: Date?) -> String {
        switch self {
        case .unavailable: return "Update checks are unavailable in this copy of Prosody."
        case .deferred: return "Waiting for audio work and downloads to finish before restarting."
        case .installing: return "Preparing to restart Prosody…"
        case .checking: return "Checking for updates…"
        default: break
        }
        guard canRelaunch else { return "Finish audio work and model downloads to check for updates." }
        let date = lastCheck.map { "Last checked \($0.formatted(date: .abbreviated, time: .shortened))." }
        switch self {
        case .available: return "An update is available to review."
        case .noUpdate: return ["No updates available for this Mac.", date].compactMap { $0 }.joined(separator: " ")
        case .cancelled: return "Installation cancelled."
        case .moveToApplications: return "Move Prosody to Applications and reopen it to update."
        case .failed: return "Couldn’t complete the update. Check your connection and try again."
        default: return date ?? "No checks yet."
        }
    }
}

/// Sparkle owns the signed feed, download, installation and relaunch.
/// Prosody owns the policy for when it can safely relinquish the process.
@MainActor
final class SoftwareUpdates: NSObject, ObservableObject, SPUUpdaterDelegate, SPUStandardUserDriverDelegate {
    @Published private(set) var status: SoftwareUpdateStatus = .unavailable
    @Published private(set) var canCheck = false
    private weak var model: AppModel?
    private var controller: SPUStandardUpdaterController?
    private var subscriptions: Set<AnyCancellable> = []
    private var deferredInstall: Task<Void, Never>?
    private var holdsRelaunchLock = false

    init(model: AppModel) { self.model = model }

    // Keep Sparkle’s standard UI. Both menus and General also surface a pending update
    // so a background alert can be brought forward without posting notifications.
    nonisolated var supportsGentleScheduledUpdateReminders: Bool { true }
    var actionTitle: String { status == .available ? "Review Update…" : "Check for Updates…" }
    var feedback: String {
        status.feedback(canRelaunch: model?.canRelaunchForUpdate == true, lastCheck: controller?.updater.lastUpdateCheckDate)
    }

    static func automaticChecks(preference: Bool, sparkleDefaults: UserDefaults) -> Bool {
        // Beta builds stored the same choice in two domains. Never turn a saved No into Yes.
        preference && (sparkleDefaults.object(forKey: "SUEnableAutomaticChecks") == nil
                       || sparkleDefaults.bool(forKey: "SUEnableAutomaticChecks"))
    }

    func start() {
        guard controller == nil, let model, model.isInteractiveLaunch,
              let info = Bundle.main.infoDictionary,
              info["SUFeedURL"] != nil, info["SUPublicEDKey"] != nil,
              info["SURequireSignedFeed"] as? Bool == true,
              info["SUVerifyUpdateBeforeExtraction"] as? Bool == true,
              info["SUAllowsAutomaticUpdates"] as? Bool == false else { return }
        let controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: self)
        let updater = controller.updater
        let preferences = model.preferences
        let enabled = Self.automaticChecks(preference: preferences.checkForUpdates, sparkleDefaults: .standard)
        if preferences.checkForUpdates != enabled { preferences.checkForUpdates = enabled }
        if updater.automaticallyChecksForUpdates != enabled { updater.automaticallyChecksForUpdates = enabled }
        if updater.sendsSystemProfile { updater.sendsSystemProfile = false }
        // Start the controller's own updater directly to report configuration failure in General.
        do { try updater.start() } catch { return }
        self.controller = controller
        status = .idle
        updater.publisher(for: \.canCheckForUpdates)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.canCheck = $0 }
            .store(in: &subscriptions)
        preferences.$checkForUpdates.removeDuplicates().dropFirst()
            .sink { [weak updater] enabled in
                if let updater, updater.automaticallyChecksForUpdates != enabled {
                    updater.automaticallyChecksForUpdates = enabled
                }
            }
            .store(in: &subscriptions)
    }

    func check() {
        guard canCheck, let controller, controller.updater.canCheckForUpdates,
              model?.canRelaunchForUpdate == true else { return }
        controller.checkForUpdates(nil)
    }

    func updater(_ updater: SPUUpdater, mayPerform updateCheck: SPUUpdateCheck) throws {
        status = .checking
    }

    func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        status = .available
    }

    func updater(_ updater: SPUUpdater, shouldPostponeRelaunchForUpdate item: SUAppcastItem,
                 untilInvokingBlock installHandler: @escaping () -> Void) -> Bool {
        postponeRelaunchIfBusy(installHandler)
    }

    func postponeRelaunchIfBusy(_ installHandler: @escaping () -> Void) -> Bool {
        guard model?.canRelaunchForUpdate == false else {
            reserveRelaunch()
            return false
        }
        status = .deferred
        model?.lastNotice = feedback
        deferredInstall?.cancel()
        deferredInstall = Task { @MainActor [weak self] in
            while self?.model?.canRelaunchForUpdate == false {
                do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
            }
            guard let self, !Task.isCancelled else { return }
            self.deferredInstall = nil
            self.reserveRelaunch()
            installHandler()
        }
        return true
    }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: (any Error)?) {
        status = .finished(error: error)
        if holdsRelaunchLock {
            model?.isTransitioning = false
            holdsRelaunchLock = false
        }
        deferredInstall?.cancel()
        deferredInstall = nil
    }

    private func reserveRelaunch() {
        status = .installing
        model?.preferences.flushBeforeUpdate()
        model?.isTransitioning = true
        holdsRelaunchLock = true
    }
}

extension AppModel {
    var canRelaunchForUpdate: Bool {
        canBrowseSessions && !isCompressingAudio && modelDownloadingID == nil && modelDownloadTask == nil
            && !dictation.hasPendingCleanup
    }
}