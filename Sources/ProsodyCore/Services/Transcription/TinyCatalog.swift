import Foundation
import CTinyASR

/// The catalog is shipped inside the signed app. Never take file names or revisions from a remote manifest.
struct TinyCatalog: Decodable, Sendable {
    struct Asset: Decodable, Sendable {
        let bytes: Int64
        let sha256: String
    }
    struct Receipt: Codable {
        let revision: String
        let pack: String
        let sizes: [String: Int64]
    }
    let revision: String
    let files: [String: Asset]
    let languages: [String: String]
    static let shared: Self = {
        guard let location = ProsodyResources.url(named: "TinyASR.json"),
              let data = try? Data(contentsOf: location),
              let catalog = try? JSONDecoder().decode(Self.self, from: data) else {
            return Self(revision: "", files: [:], languages: [:])
        }
        return catalog
    }()

    private func resources(_ pack: String) -> [(String, String)] {
        [(pack + ".tzf.gz", "model.tzf"), ("silero_vad.onnx.gz", "silero_vad.onnx")]
    }

    func bytes(for pack: String) -> Int64 {
        resources(pack).reduce(0) { $0 + (files[$1.0]?.bytes ?? 0) }
    }

    func isInstalled(_ pack: String, at directory: URL) -> Bool {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent("receipt.json")),
              let receipt = try? JSONDecoder().decode(Receipt.self, from: data),
              receipt.revision == revision, receipt.pack == pack else { return false }
        return resources(pack).allSatisfy { _, name in
            guard let size = receipt.sizes[name], size > 0,
                  let info = try? directory.appendingPathComponent(name)
                    .resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
                  let length = info.fileSize else { return false }
            return info.isRegularFile == true && info.isSymbolicLink != true && Int64(length) == size
        }
    }

    func install(_ pack: String, at directory: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        let names = resources(pack)
        let assets = try names.map { name, _ -> SpeechModelPackage.Asset in
            guard let asset = files[name], asset.sha256.count == 64 else { throw STTModelManagerError.invalidModel }
            return .init(path: "models/" + name, bytes: asset.bytes, sha256: asset.sha256)
        }
        let package = SpeechModelPackage(repository: "TelegramMessenger/TinyASR", revision: revision, files: assets)
        try await package.download(to: directory) { progress($0 * 0.9) }
        var sizes: [String: Int64] = [:]
        for (name, destination) in names {
            try Task.checkCancellation()
            let source = directory.appendingPathComponent("models/" + name)
            let output = directory.appendingPathComponent(destination)
            let size = prosody_inflate(source.path, output.path, 128 * 1024 * 1024)
            guard size > 0 else { throw STTModelManagerError.downloadFailed("Could not unpack TinyASR. Check free disk space and retry.") }
            sizes[destination] = size
            try FileManager.default.removeItem(at: source)
        }
        try Task.checkCancellation()
        let receipt = Receipt(revision: revision, pack: pack, sizes: sizes)
        try JSONEncoder().encode(receipt).write(to: directory.appendingPathComponent("receipt.json"), options: .atomic)
    }
}
