import Foundation

/// Each choice has a stable persisted ID. Languages from one pack share a single download.
public struct SpeechModel: RawRepresentable, CaseIterable, Sendable, Hashable {
    public let rawValue: String
    let tinyLanguage: String?

    private init(_ id: String, language: String? = nil) {
        rawValue = id
        tinyLanguage = language
    }

    public static let unified = Self("parakeet-unified")
    public static let tdtV3 = Self("parakeet-v3")
    public static let fluidSpeechPro = Self("fluid-speech-pro")
    public static let tinyASR = Self("tinyasr", language: "en")
    static let standard: [Self] = [.unified, .tdtV3, .fluidSpeechPro]
    static let tinyChoices: [Self] = TinyCatalog.shared.languages.keys.map { code in
        code == "en" ? Self.tinyASR : Self("tinyasr-" + code, language: code)
    }.sorted { $0.languageTitle.localizedStandardCompare($1.languageTitle) == .orderedAscending }
    public static let allCases: [Self] = standard + tinyChoices
    private static let lookup = Dictionary(uniqueKeysWithValues: allCases.map { ($0.rawValue, $0) })

    public init?(rawValue: String) {
        guard let value = Self.lookup[rawValue] else { return nil }
        self = value
    }

    var engineID: STTEngineID { tinyLanguage == nil ? .parakeet : .tinyASR }
    var tinyPack: String? { tinyLanguage.flatMap { TinyCatalog.shared.languages[$0] } }
    var languageTitle: String {
        guard let code = tinyLanguage else { return "" }
        let parts = code.split(maxSplits: 1, whereSeparator: { $0 == "-" || $0 == "_" })
        let base = String(parts[0])
        let language = Locale.current.localizedString(forLanguageCode: base) ?? base
        guard parts.count == 2 else { return language }
        let suffix = String(parts[1])
        let variant = Locale.current.localizedString(forIdentifier: code.replacingOccurrences(of: "_", with: "-"))
        if let variant, variant != language, !variant.contains("Unknown") { return variant }
        return "\(language) (\(suffix))"
    }

    public var descriptor: STTModelDescriptor {
        if tinyLanguage != nil {
            let pack = tinyPack ?? ""
            return STTModelDescriptor(id: rawValue, engineID: .tinyASR, displayName: "TinyASR · " + languageTitle,
                languages: [languageTitle], supportsStreaming: true, supportsWordTimestamps: true,
                estimatedDownloadBytes: TinyCatalog.shared.bytes(for: pack))
        }
        let name: String
        let bytes: Int64
        switch self {
        case .unified: (name, bytes) = ("Parakeet Unified", 565_000_000)
        case .tdtV3: (name, bytes) = ("Parakeet TDT v3", 483_000_000)
        default: (name, bytes) = ("Fluid Speech Pro", 652_000_000)
        }
        return STTModelDescriptor(
            id: rawValue, engineID: .parakeet, displayName: name,
            languages: self == .unified ? ["English"] : ["25 languages"],
            supportsStreaming: self == .unified, supportsWordTimestamps: true,
            estimatedDownloadBytes: bytes
        )
    }

    var folderName: String {
        if let tinyPack { return "tinyasr-" + tinyPack }
        return self == .unified ? AppConstants.modelCacheFolderName : rawValue
    }

    init?(descriptor: STTModelDescriptor) {
        self.init(rawValue: descriptor.id)
        guard engineID == descriptor.engineID else { return nil }
    }
}

/// Keeps the existing engine lookup API while exposing only shipped adapters.
public struct STTRegistry: Sendable {
    public init() {}

    public func availableEngines() async -> [STTEngineDescriptor] {
        [STTEngineDescriptor(id: .parakeet, displayName: "Parakeet", detail: "On-device speech recognition"),
         TinyASREngine.info]
    }

    public func availableModels(for engine: STTEngineID) async -> [STTModelDescriptor] {
        SpeechModel.allCases.filter { $0.engineID == engine }.map(\.descriptor)
    }

    public func descriptor(for engine: STTEngineID) async -> STTEngineDescriptor? {
        await availableEngines().first { $0.id == engine }
    }

    public func model(id: String, for engine: STTEngineID) async -> STTModelDescriptor? {
        await availableModels(for: engine).first { $0.id == id }
    }
}
