import CTinyASR
import Darwin
import Foundation
import os

/// Only the weights are shared. Each source owns its own decoder, VAD state and audio clock.
struct TinyASRRecognizer: DictationRecognitionModel, Sendable {
    private let weights: OSAllocatedUnfairLock<TinyASRWeights?>

    static func load(from directory: URL, language: String, threads: UInt32? = nil) throws -> TinyASRRecognizer {
        try Task.checkCancellation()
        guard tinyasr_version() == 10 else { throw TinyASRFailure("Expected runtime API version 10.") }
        guard directory.isFileURL, !language.isEmpty, !language.utf8.contains(0),
              !language.contains(where: { $0.isWhitespace || ",;|+".contains($0) }) else {
            throw TinyASRFailure("Select one recognition language and a local model directory.")
        }
        let model = directory.appendingPathComponent("model.tzf").path
        let vad = directory.appendingPathComponent("silero_vad.onnx").path
        let handle = try tinyASRHandle { tinyasr_load_file(model, vad, $0, $1) }
        let weights = TinyASRWeights(handle: handle, language: language)
        try Task.checkCancellation()
        tinyasr_set_threads(handle, threads ?? performanceCores)
        // Let v10 resolve the language (including script variants) during preparation,
        // not after capture has started. An empty file decoder does no inference.
        _ = try TinyASRNativeDecoder(weights: weights, live: false)
        return Self(weights: OSAllocatedUnfairLock(initialState: weights))
    }

    static var performanceCores: UInt32 {
        var count: UInt32 = 0
        var size = MemoryLayout.size(ofValue: count)
        if sysctlbyname("hw.perflevel0.physicalcpu", &count, &size, nil, 0) == 0, count > 0 { return count }
        return UInt32(max(1, min(4, ProcessInfo.processInfo.activeProcessorCount)))
    }

    func makeSession(
        source: AudioSource, configuration: TranscriptSegmentationConfiguration, live: Bool
    ) -> TinyASRSession {
        session(source: source, configuration: configuration, live: live, publishesUpdates: true)
    }

    func makeDictationSession(configuration: TranscriptSegmentationConfiguration) -> any DictationRecognitionSession {
        // Dictation consumes only the final return value. Never queue unobserved partials.
        session(source: .microphone, configuration: configuration, live: true, publishesUpdates: false)
    }

    func session(
        source: AudioSource, configuration: TranscriptSegmentationConfiguration, live: Bool, publishesUpdates: Bool
    ) -> TinyASRSession {
        let leased = weights.withLock { $0 }
        return TinyASRSession(source: source, configuration: configuration, live: live, publishesUpdates: publishesUpdates) {
            guard let leased else { throw STTError.modelNotLoaded }
            return try TinyASRNativeDecoder(weights: leased, live: live)
        }
    }

    func reset() async throws {} // No utterance state lives on the model.
    func unload() async { weights.withLock { $0 = nil } }
}

private struct TinyASRFailure: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { "TinyASR: \(message)" }
}

private func tinyASRHandle(_ create: (UnsafeMutablePointer<CChar>?, Int) -> OpaquePointer?) throws -> OpaquePointer {
    var error = [CChar](repeating: 0, count: 512)
    if let handle = error.withUnsafeMutableBufferPointer({ create($0.baseAddress, $0.count) }) { return handle }
    let bytes = error.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
    throw TinyASRFailure(bytes.isEmpty ? "Could not initialize recognition." : String(decoding: bytes, as: UTF8.self))
}

/// The C API permits concurrent sessions on one model after thread configuration.
/// A decoder retains this owner until *after* its native session/file is freed.
private final class TinyASRWeights: @unchecked Sendable {
    let handle: OpaquePointer
    let language: String

    init(handle: OpaquePointer, language: String) {
        self.handle = handle
        self.language = language
    }

    deinit { tinyasr_free(handle) }
}

/// Synchronous, actor-confined boundary. nil means end of input. One call may
/// produce several file pieces; each response must be consumed before the next.
protocol TinyASRDecoding: AnyObject {
    func process(_ pcm: UnsafeBufferPointer<Float>?, receive: (Data) throws -> Void) throws
}

private final class TinyASRNativeDecoder: TinyASRDecoding {
    private let weights: TinyASRWeights
    private let handle: OpaquePointer
    private let live: Bool

    init(weights: TinyASRWeights, live: Bool) throws {
        self.weights = weights
        self.live = live
        handle = try tinyASRHandle { error, size in
            if live {
                return tinyasr_session_new(weights.handle, weights.language, nil, 4, 0, error, size)
            }
            return tinyasr_file_new(weights.handle, weights.language, 4, error, size)
        }
    }

    deinit {
        if live { tinyasr_session_free(handle) } else { tinyasr_file_free(handle) }
    }

    func process(_ pcm: UnsafeBufferPointer<Float>?, receive: (Data) throws -> Void) throws {
        if live {
            let response: UnsafePointer<CChar>?
            if let pcm { response = tinyasr_session_push(handle, pcm.baseAddress, pcm.count) }
            else { response = tinyasr_session_finish(handle) }
            guard let response else { throw TinyASRFailure("No response from the live decoder.") }
            // Most microphone packets yield exactly `[]`.
            let count = strlen(response)
            if count != 2 { try receive(Data(bytes: response, count: count)) }
        } else {
            if let pcm { tinyasr_file_push(handle, pcm.baseAddress, pcm.count) }
            else { tinyasr_file_finish(handle) }
            while let piece = tinyasr_file_next(handle) {
                try receive(Data(bytes: piece, count: strlen(piece)))
            }
        }
    }
}

actor TinyASRSession: STTSession, DictationRecognitionSession {
    nonisolated let updates: AsyncStream<STTUpdate>
    private let continuation: AsyncStream<STTUpdate>.Continuation
    private nonisolated let cancelled = OSAllocatedUnfairLock(initialState: false)
    private let source: AudioSource
    private let configuration: TranscriptSegmentationConfiguration
    private let live: Bool
    private let publishesUpdates: Bool
    private let json = JSONDecoder()
    private var decoder: Result<any TinyASRDecoding, Error>?
    private var origin: TimeInterval?
    private var sampleCount = 0
    private var block = TinyASRBlock()
    private var previewStart: TimeInterval?
    private var finalized: [TranscriptSegment] = []

    init(
        source: AudioSource, configuration: TranscriptSegmentationConfiguration, live: Bool,
        publishesUpdates: Bool = true, open: @Sendable () throws -> any TinyASRDecoding
    ) {
        self.source = source
        self.configuration = configuration
        self.live = live
        self.publishesUpdates = publishesUpdates
        (updates, continuation) = AsyncStream.makeStream()
        // makeSession is synchronous and nonthrowing. Surface native construction
        // errors on the first throwing operation, even for a zero-length input.
        decoder = Result(catching: open)
    }

    deinit { continuation.finish() }

    func append(samples: [Float], startTime: TimeInterval) throws {
        do {
            try push(samples, startTime: startTime, endLimit: .infinity)
        } catch {
            close()
            throw error
        }
    }

    func finish() throws -> FinalTranscript {
        try complete(appending: [], startTime: 0, endLimit: .infinity)
    }

    func finishDictation(appending samples: [Float], startTime: TimeInterval, endTime: TimeInterval) throws -> FinalTranscript {
        guard startTime.isFinite, startTime >= 0, endTime.isFinite, endTime >= startTime,
              endTime >= (origin ?? startTime) else {
            close()
            throw STTError.invalidAudio
        }
        return try complete(appending: samples, startTime: startTime, endLimit: endTime)
    }

    // Signal between native calls even when a large append is occupying this actor.
    // Waiting for close also ensures in-flight inference has returned before reset.
    nonisolated func cancel() async {
        cancelled.withLock { $0 = true }
        await close()
    }

    private func close() {
        decoder = nil
        finalized.removeAll()
        block = TinyASRBlock()
        continuation.finish()
    }

    private func checkCancellation() throws {
        try Task.checkCancellation()
        if cancelled.withLock({ $0 }) { throw CancellationError() }
    }

    private func push(_ samples: [Float], startTime: TimeInterval, endLimit: TimeInterval) throws {
        guard decoder != nil else { throw STTError.sessionFinished }
        guard startTime.isFinite, startTime >= 0 else { throw STTError.invalidAudio }
        guard !samples.isEmpty else { return }
        // Dictation repeats the same origin for successive buffers. Native word
        // times are relative to the first sample, not to the current push.
        if origin == nil { origin = startTime }
        for offset in stride(from: 0, to: samples.count, by: 16_000) {
            try checkCancellation()
            let chunk = samples[offset..<min(offset + 16_000, samples.count)]
            sampleCount += chunk.count
            if chunk.allSatisfy({ $0 >= -1 && $0 <= 1 }) {
                try chunk.withUnsafeBufferPointer { try process($0, endLimit: endLimit) }
            } else {
                // Resampling can overshoot full scale. Copy at most one second,
                // and only for those buffers that actually require clipping.
                guard chunk.allSatisfy(\.isFinite) else { throw STTError.invalidAudio }
                let clipped = chunk.map { min(1, max(-1, $0)) }
                try clipped.withUnsafeBufferPointer { try process($0, endLimit: endLimit) }
            }
        }
    }

    private func complete(appending samples: [Float], startTime: TimeInterval, endLimit: TimeInterval) throws -> FinalTranscript {
        defer { close() }
        if !samples.isEmpty { try push(samples, startTime: startTime, endLimit: endLimit) }
        try process(nil, endLimit: endLimit)
        flush()
        if publishesUpdates { continuation.yield(.status(.finished)) }
        return FinalTranscript(segments: finalized)
    }

    private func process(_ pcm: UnsafeBufferPointer<Float>?, endLimit: TimeInterval) throws {
        guard let decoder else { throw STTError.sessionFinished }
        try checkCancellation()
        let start = origin ?? 0
        let end = min(endLimit, start + Double(sampleCount) / 16_000)
        try decoder.get().process(pcm) { data in
            try checkCancellation()
            if live {
                try consume(json.decode([Event].self, from: data), start: start, end: end)
            } else {
                commit(try json.decode([Word].self, from: data), start: start, end: end)
            }
        }
        try checkCancellation()
    }

    private struct Event: Decodable {
        let type: String
        let words: [Word]?
        let open: [Word]?
        let tail: [Word]?
    }

    private struct Word: Decodable {
        let text: String
        let start: TimeInterval
        let end: TimeInterval
        let join: Bool?

        func timed(origin: TimeInterval, limit: TimeInterval) -> TranscriptWord? {
            guard start.isFinite, end.isFinite, start >= 0, end >= start else { return nil }
            let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            return TranscriptWord(text: text, start: min(origin + start, limit), end: min(origin + end, limit))
        }
    }

    private func consume(_ events: [Event], start: TimeInterval, end: TimeInterval) throws {
        var partial: [Word]?
        for event in events {
            switch event.type {
            case "eou": continue // Diagnostic only; the subsequent commit owns the words.
            case "commit":
                guard let words = event.words else { throw TinyASRFailure("Missing committed words.") }
                commit(words, start: start, end: end)
                partial = []
            case "partial":
                guard let open = event.open, let tail = event.tail else { throw TinyASRFailure("Incomplete partial.") }
                if publishesUpdates { partial = open + tail }
            default:
                // `replace` only occurs with an optional paragraph model. We never
                // bind one: already published recovery segments are append-only.
                throw TinyASRFailure("Unexpected live event.")
            }
        }
        guard publishesUpdates, let partial else { return }
        // Keep the committed prefix, but replace (never append to) the last hypothesis.
        var preview = block
        for item in partial {
            if let word = item.timed(origin: start, limit: end) { preview.add(word, join: item.join == true) }
        }
        if let segment = preview.segment(source: source, final: false) {
            previewStart = segment.start
            continuation.yield(.provisional(source: source, segment: segment))
        } else if let previewStart {
            // Silence can retract a hypothesis without ever committing a word.
            let empty = TranscriptSegment(id: block.id, source: source, start: previewStart, end: previewStart,
                                          text: "", isFinal: false)
            continuation.yield(.provisional(source: source, segment: empty))
            self.previewStart = nil
        }
    }

    private func commit(_ words: [Word], start: TimeInterval, end: TimeInterval) {
        for item in words {
            guard let word = item.timed(origin: start, limit: end) else { continue }
            if let previous = block.words.last, !TinyASRBlock.isSuffix(word.text),
               block.endsSentence || block.words.count >= configuration.maximumWordsPerSegment
                || word.start - previous.end >= configuration.pauseThreshold {
                flush()
            }
            block.add(word, join: item.join == true)
        }
        if block.endsSentence { flush() }
    }

    private func flush() {
        guard let segment = block.segment(source: source, final: true) else { return }
        finalized.append(segment)
        if publishesUpdates { continuation.yield(.final(source: source, segment: segment)) }
        block = TinyASRBlock()
        previewStart = nil
    }
}

/// Unlike SentencePiece, v10 returns already timed units. In particular, joined
/// Chinese characters and Khmer syllables still have their own playback times.
private struct TinyASRBlock {
    let id = UUID()
    private(set) var words: [TranscriptWord] = []
    private var text = ""

    static func isSuffix(_ text: String) -> Bool {
        text.allSatisfy { ".,;:!?…%)]}»”’。，、？！；：）」』》។؟،؛".contains($0) }
    }

    var endsSentence: Bool {
        guard let mark = text.last(where: { !"\"'»”’)]}）」』》".contains($0) }) else { return false }
        return ".!?…。？！។؟".contains(mark)
    }

    mutating func add(_ word: TranscriptWord, join: Bool) {
        if let last = text.last, !join, !Self.isSuffix(word.text), !"([{«“‘（「『《".contains(last) { text += " " }
        text += word.text
        words.append(word)
    }

    func segment(source: AudioSource, final: Bool) -> TranscriptSegment? {
        guard let first = words.first, let last = words.last else { return nil }
        return TranscriptSegment(id: id, source: source, start: first.start, end: last.end,
                                 text: text, words: words, isFinal: final)
    }
}
