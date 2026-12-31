import Foundation

extension SpeechModel {
    func makeEngine(configuration: TranscriptSegmentationConfiguration, inventory: STTModelManager, live: Bool) -> any STTEngine {
        if tinyLanguage != nil { return TinyASREngine(configuration: configuration, inventory: inventory, live: live) }
        return ParakeetEngine(segmentationConfiguration: configuration, inventory: inventory)
    }
}

actor TinyASREngine: STTEngine {
    static let info = STTEngineDescriptor(id: .tinyASR, displayName: "TinyASR", detail: "On-device INT4 speech recognition")
    nonisolated let descriptor = TinyASREngine.info
    private let configuration: TranscriptSegmentationConfiguration
    private let inventory: STTModelManager
    private let live: Bool
    private var recognizer: TinyASRRecognizer?

    init(configuration: TranscriptSegmentationConfiguration, inventory: STTModelManager, live: Bool) {
        self.configuration = configuration
        self.inventory = inventory
        self.live = live
    }

    func prepare(model: STTModelDescriptor, progress: @Sendable @escaping (Double) -> Void) async throws {
        guard let speech = SpeechModel(descriptor: model), let language = speech.tinyLanguage else {
            throw STTError.unsupportedModel(model.id)
        }
        await unload()
        let directory = try await inventory.installedURL(for: speech)
        try Task.checkCancellation()
        recognizer = try TinyASRRecognizer.load(from: directory, language: language)
        progress(1)
    }

    func makeSession(source: AudioSource) async throws -> any STTSession {
        guard let recognizer else { throw STTError.failed("TinyASR is not prepared.") }
        return recognizer.makeSession(source: source, configuration: configuration, live: live)
    }

    func unload() async {
        let previous = recognizer
        recognizer = nil
        await previous?.unload()
    }
}
