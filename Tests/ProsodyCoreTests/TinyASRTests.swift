import Foundation
import Testing
@_spi(Validation) @testable import ProsodyCore

struct TinyASRTests {
    @Test func catalogAndEngineIdentity() async throws {
        let catalog = TinyCatalog.shared
        #expect(catalog.revision.count == 40)
        #expect(Set(catalog.languages.values).count == 37)
        #expect(SpeechModel.tinyChoices.count == 94)
        #expect(SpeechModel(rawValue: "tinyasr-../en") == nil)
        let models = await STTRegistry().availableModels(for: .tinyASR)
        #expect(models.count == catalog.languages.count)
        for descriptor in models {
            let model = try #require(SpeechModel(descriptor: descriptor))
            let pack = try #require(model.tinyPack)
            #expect(descriptor.supportsStreaming && descriptor.supportsWordTimestamps)
            #expect(catalog.files[pack + ".tzf.gz"]?.sha256.count == 64)
            #expect((descriptor.estimatedDownloadBytes ?? 0) > 25_000_000)
            #expect(model.engineID == .tinyASR)
        }
        #expect(SpeechModel(rawValue: "tinyasr-ru")?.folderName == SpeechModel.tinyASR.folderName)
        #expect(SpeechModel(rawValue: "tinyasr-es")?.folderName != SpeechModel.tinyASR.folderName)
    }

    @Test func rejectsPartialInstall() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let inventory = STTModelManager(rootURL: root)
        let descriptor = SpeechModel.tinyASR.descriptor
        let directory = await inventory.modelURL(for: descriptor)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data([0]).write(to: directory.appendingPathComponent("model.tzf"))
        let ready = await inventory.isInstalled(descriptor)
        #expect(!ready)
        try await inventory.remove(descriptor)
        #expect(!FileManager.default.fileExists(atPath: directory.path))
    }

    @Test @MainActor func setupDoesNotResetOptOutOrAppearInAutomation() throws {
        let suite = "prosody.tests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let prefs = ProsodyPreferences(defaults: defaults)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        func claim(demo: Bool = false, arguments: [String] = [], environment: [String: String] = [:]) -> Bool {
            FirstRunSetup.claimIfInteractive(demoMode: demo, arguments: arguments, environment: environment,
                preferences: prefs, supportRoot: root, sparkleDefaults: defaults, outputRoot: root)
        }
        #expect(!claim(demo: true))
        for mode in ["--request-permissions", "--show-controls", "--hardware-recording-fixture"] {
            #expect(!claim(arguments: [mode]))
        }
        #expect(!claim(environment: ["XCTestConfigurationFilePath": "test"]))
        #expect(!claim(environment: ["PROSODY_SHOW_CONTROLS": "1"]))
        #expect(defaults.object(forKey: "setup.presented") == nil)
        #expect(!prefs.checkForUpdates)
        #expect(claim())
        #expect(!claim())
        #expect(!FileManager.default.fileExists(atPath: root.path))
        prefs.sttModelID = "tinyasr-es"
        let restored = ProsodyPreferences(defaults: defaults)
        #expect(restored.sttEngineID == .tinyASR)
        #expect(restored.sttModelID == "tinyasr-es")
        defaults.set(false, forKey: "SUEnableAutomaticChecks")
        #expect(!SoftwareUpdates.automaticChecks(preference: true, sparkleDefaults: defaults))
        #expect(!FirstRunSetup.isInteractive(demoMode: true, arguments: [], environment: [:]))
        #expect(!FirstRunSetup.isInteractive(demoMode: false, arguments: ["--show-controls"], environment: [:]))
        #expect(FirstRunSetup.isInteractive(demoMode: false, arguments: [], environment: [:]))
        #expect(SoftwareUpdateStatus.deferred.feedback(canRelaunch: false, lastCheck: nil).contains("audio"))
        let imported = try PreferenceArchive(title: "Test", values: [
            "preferences.checkForUpdates": true, "preferences.captureMode": CaptureMode.microphone.rawValue
        ])
        _ = try restored.importSettings(imported)
        #expect(!restored.checkForUpdates)
        #expect(restored.captureMode == .microphone)
    }

    @Test @MainActor func upgradeSkipsFirstRunAndKeepsSettings() throws {
        let suite = "prosody.tests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let prefs = ProsodyPreferences(defaults: defaults)
        prefs.sttModelID = SpeechModel.tdtV3.rawValue
        prefs.checkForUpdates = false
        #expect(!prefs.claimFirstRun(supportRoot: root, sparkleDefaults: defaults, outputRoot: root))
        #expect(prefs.sttModelID == SpeechModel.tdtV3.rawValue)
        #expect(!prefs.checkForUpdates)
    }

    @Test @MainActor func updateRelaunchWaitsForAudioAndModelDownloads() async throws {
        let suite = "prosody.tests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = ProsodyPreferences(defaults: defaults)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let model = AppModel(preferences: preferences, demoMode: true, supportRootURL: root,
                             registerHotkey: false, loadStoredState: false)
        model.isImportingAudio = true
        model.modelDownloadingID = SpeechModel.tinyASR.rawValue
        var installations = 0
        let deferred = model.softwareUpdates.postponeRelaunchIfBusy { installations += 1 }
        #expect(deferred)
        #expect(model.softwareUpdates.status == .deferred)
        #expect(installations == 0)
        model.isImportingAudio = false
        #expect(!model.canRelaunchForUpdate)
        #expect(installations == 0)
        model.modelDownloadingID = nil
        let clock = ContinuousClock()
        let timeout = clock.now.advanced(by: .seconds(3))
        while installations == 0 && clock.now < timeout { try await Task.sleep(for: .milliseconds(20)) }
        #expect(installations == 1)
        #expect(model.softwareUpdates.status == .installing)
        #expect(model.isTransitioning)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["PROSODY_QA_TINYASR"] == "1"))
    func nativeTinyASRAndPackagedCLI() async throws {
        let environment = ProcessInfo.processInfo.environment
        let path = try #require(environment["PROSODY_QA_AUDIO"])
        let cli = try #require(environment["PROSODY_QA_PACKAGED_CLI"])
        let audio = URL(fileURLWithPath: path)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("TinyASR-QA-\(UUID())", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let models = root.appendingPathComponent("Models", isDirectory: true)
        let inventory = STTModelManager(rootURL: models)
        let model = SpeechModel.tinyASR
        let related = try #require(SpeechModel(rawValue: "tinyasr-ru"))
        let batch = AudioFileTranscriber(inventory: inventory)
        do {
            _ = try await batch.transcribe(files: [.microphone: [audio]], model: model)
            Issue.record("A missing model unexpectedly transcribed audio")
        } catch STTModelManagerError.modelNotFound {}

        try await inventory.install(model.descriptor) { _ in }
        #expect(await inventory.isInstalled(related.descriptor))
        let expected = "meeting notes"
        let batchResult = try await batch.transcribe(files: [.microphone: [audio]], model: model)
        #expect(batchResult.transcript.rawText.localizedCaseInsensitiveContains(expected))
        #expect(valid(batchResult.transcript.segments, source: .microphone, duration: batchResult.duration))
        print("TinyASR file transcription PASS")

        let fixture = try await readFixture(audio)
        let engine = model.makeEngine(configuration: .init(), inventory: inventory, live: true)
        try await engine.prepare(model: model.descriptor) { _ in }
        let mic = try await engine.makeSession(source: .microphone)
        let system = try await engine.makeSession(source: .system)
        let updates = Task { () -> [STTUpdate] in
            var seen: [STTUpdate] = []
            for await update in system.updates { seen.append(update) }
            return seen
        }
        for chunk in fixture.chunks where !chunk.samples.isEmpty {
            async let first: Void = mic.append(samples: chunk.samples, startTime: chunk.startTime)
            async let second: Void = system.append(samples: chunk.samples, startTime: chunk.startTime)
            _ = try await (first, second)
        }
        let first = try await mic.finish()
        let second = try await system.finish()
        #expect(Transcript(segments: first.segments).rawText.localizedCaseInsensitiveContains(expected))
        #expect(first.segments.map(\.text) == second.segments.map(\.text))
        #expect(valid(second.segments, source: .system, duration: fixture.duration))
        let seen = await updates.value
        #expect(seen.contains { if case .provisional = $0 { true } else { false } })
        #expect(seen.contains { if case .final = $0 { true } else { false } })
        let cancelled = try await engine.makeSession(source: .system)
        await cancelled.cancel()
        do { _ = try await cancelled.finish(); Issue.record("Cancelled decoder returned a result") }
        catch STTError.sessionFinished {}
        await engine.unload()
        print("TinyASR concurrent live tracks PASS")

        let dictation = DictationRecognizer(idleRetention: .zero) {
            try await ParakeetDictationModel.loadInstalled(model, inventory: inventory)
        }
        let packets = AsyncStream<CapturedAudioPacket> { continuation in
            for chunk in fixture.chunks where !chunk.samples.isEmpty {
                continuation.yield(.init(source: .microphone, presentationTime: chunk.startTime,
                                         sampleRate: 16_000, samples: chunk.samples))
            }
            continuation.finish()
        }
        let result = try await dictation.transcribe(packets, configuration: .init())
        let delivered = try #require(result)
        #expect(delivered.transcript.rawText.localizedCaseInsensitiveContains(expected))
        #expect(valid(delivered.transcript.segments, source: .microphone, duration: delivered.duration))
        await dictation.releaseAndWaitIfIdle()
        print("TinyASR dictation stream PASS")

        try await Beta3WorkflowTests.checkPackagedCLI(cli: cli, audio: audio, supportRoot: root, speech: model)
        print("TinyASR packaged CLI and import PASS")

        let directory = try await inventory.installedURL(for: model)
        try await compareThreadCounts(directory: directory, fixture: fixture)
        try await inventory.remove(related.descriptor)
        #expect(!(await inventory.isInstalled(model.descriptor)))
        #expect(!(await inventory.isInstalled(related.descriptor)))
        #expect(!FileManager.default.fileExists(atPath: directory.path))
        print("TinyASR shared pack deletion PASS")
    }

    private typealias Fixture = (chunks: [AudioFilePCMChunk], duration: TimeInterval)

    private func readFixture(_ url: URL) async throws -> Fixture {
        var reader = AudioFilePCMReader(urls: [url], source: .microphone)
        var chunks: [AudioFilePCMChunk] = []
        while let chunk = try await reader.next() {
            try #require(chunks.count < 30, "Use at most 30 seconds of generated speech.")
            chunks.append(chunk)
        }
        return (chunks, reader.duration)
    }

    private func valid(_ segments: [TranscriptSegment], source: AudioSource, duration: TimeInterval) -> Bool {
        !segments.isEmpty && segments.allSatisfy { segment in
            segment.source == source && segment.isFinal && segment.start >= 0 && segment.start <= segment.end
                && segment.end <= duration + 0.1 && !segment.words.isEmpty
                && segment.words.allSatisfy { $0.start >= segment.start && $0.start <= $0.end && $0.end <= duration + 0.1 }
        }
    }

    private func compareThreadCounts(directory: URL, fixture: Fixture) async throws {
        let clock = ContinuousClock()
        let defaultThreads = TinyASRRecognizer.performanceCores
        let settings = Array(Set([UInt32(1), defaultThreads])).sorted()
        var weights: [UInt32: TinyASRRecognizer] = [:]
        var samples: [UInt32: [Double]] = [:]
        var expected: [String]?
        for threads in settings {
            let before = clock.now
            weights[threads] = try TinyASRRecognizer.load(from: directory, language: "en", threads: threads)
            print("TinyASR model load (\(threads) threads): \(before.duration(to: clock.now))")
        }
        // Drop the first inference for each count. Alternate AB/BA so one
        // setting doesn't always run first. Hosted-runner timings are not a gate.
        for pass in 0...4 {
            for threads in (pass.isMultiple(of: 2) ? settings : Array(settings.reversed())) {
                let recognizer = try #require(weights[threads])
                let before = clock.now
                let session = recognizer.session(source: .microphone, configuration: .init(), live: false, publishesUpdates: false)
                for chunk in fixture.chunks where !chunk.samples.isEmpty {
                    try await session.append(samples: chunk.samples, startTime: chunk.startTime)
                }
                let result = try await session.finish()
                let elapsed = before.duration(to: clock.now).components
                let seconds = Double(elapsed.seconds) + Double(elapsed.attoseconds) * 1e-18
                #expect(valid(result.segments, source: .microphone, duration: fixture.duration))
                let words = result.segments.map(\.text)
                if let expected { #expect(words == expected) } else { expected = words }
                if pass != 0 { samples[threads, default: []].append(seconds) }
            }
        }
        for threads in settings {
            let times = try #require(samples[threads]).sorted()
            let median = (times[1] + times[2]) / 2
            print("TinyASR \(threads) threads: \(times) s, median \(median) s, \(fixture.duration / median)x real time")
            await weights[threads]?.unload()
        }
    }
}
