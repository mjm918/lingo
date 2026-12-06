import Foundation
import WhisperKit

/// Speech to text on this Mac with Whisper (via WhisperKit and Core ML).
/// The model downloads once (about 630 MB) and then works offline.
actor SpeechTranscriber {
    static let shared = SpeechTranscriber()
    static let modelName = "openai_whisper-large-v3-v20240930_turbo_632MB"

    private var kit: WhisperKit?
    private var loading: Task<WhisperKit, Error>?

    static var modelsDirectory: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appendingPathComponent("Terjemah/Models", isDirectory: true)
    }

    /// Where WhisperKit puts the model files inside the download folder.
    static var localModelFolder: URL {
        modelsDirectory.appendingPathComponent("models/argmaxinc/whisperkit-coreml/\(modelName)", isDirectory: true)
    }

    static var isDownloaded: Bool {
        FileManager.default.fileExists(atPath: localModelFolder.appendingPathComponent("AudioEncoder.mlmodelc").path)
    }

    var isLoaded: Bool { kit != nil }

    /// Downloads (if needed) and loads the model. `progress` reports 0...1 during the download.
    @discardableResult
    func prepare(progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> WhisperKit {
        if let kit { return kit }
        if let loading { return try await loading.value }

        let task = Task { () throws -> WhisperKit in
            try FileManager.default.createDirectory(at: Self.modelsDirectory, withIntermediateDirectories: true)
            let folder: URL
            if Self.isDownloaded {
                folder = Self.localModelFolder
            } else {
                folder = try await WhisperKit.download(
                    variant: Self.modelName,
                    downloadBase: Self.modelsDirectory,
                    progressCallback: { progress($0.fractionCompleted) }
                )
            }
            let config = WhisperKitConfig(
                model: Self.modelName,
                downloadBase: Self.modelsDirectory,
                modelFolder: folder.path,
                verbose: false,
                logLevel: .error,
                prewarm: false,
                load: true,
                download: false
            )
            return try await WhisperKit(config)
        }
        loading = task
        do {
            let loaded = try await task.value
            kit = loaded
            loading = nil
            return loaded
        } catch {
            loading = nil
            throw error
        }
    }

    /// Turns 16 kHz mono audio into text. Returns the text and Whisper's language code (like "ms").
    func transcribe(_ samples: [Float], progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> (text: String, language: String) {
        let kit = try await prepare(progress: progress)
        let options = DecodingOptions(
            verbose: false,
            task: .transcribe,
            language: nil,
            temperature: 0,
            usePrefillPrompt: true,
            detectLanguage: true,
            skipSpecialTokens: true,
            withoutTimestamps: true,
            chunkingStrategy: .vad
        )
        let results = try await kit.transcribe(audioArray: samples, decodeOptions: options)
        let text = results.map(\.text).joined(separator: " ").trimmed
        return (text, results.first?.language ?? "")
    }
}
