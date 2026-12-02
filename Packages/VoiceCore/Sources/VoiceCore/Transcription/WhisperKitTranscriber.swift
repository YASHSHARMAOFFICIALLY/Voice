import Foundation
import WhisperKit

public enum WhisperKitTranscriberError: Error, Equatable {
    case modelNotDownloaded(String)
}

/// Runs Whisper on this Mac through WhisperKit. The model is loaded on first use and kept.
public actor WhisperKitTranscriber: HostedModel {
    private let modelFolder: URL
    private let tokenizerFolder: URL
    private var whisperKit: WhisperKit?

    /// - Parameters:
    ///   - modelFolder: a downloaded model, see `ModelManager.modelFolder(_:)`.
    ///   - tokenizerFolder: where the tokenizer was downloaded, normally `AppPaths.whisperModelsDir`.
    public init(modelFolder: URL, tokenizerFolder: URL) {
        self.modelFolder = modelFolder
        self.tokenizerFolder = tokenizerFolder
    }

    public init(models: ModelManager, variant: WhisperVariant, paths: AppPaths) {
        self.init(modelFolder: models.modelFolder(variant), tokenizerFolder: paths.whisperModelsDir)
    }

    public func transcribe(fileURL: URL, options: TranscriptionOptions) async throws -> [RawSegment] {
        let samples = try AudioProcessor.loadAudioAsFloatArray(fromPath: fileURL.path)
        return try await transcribe(samples: samples, options: options)
    }

    public func transcribe(samples: [Float], options: TranscriptionOptions) async throws -> [RawSegment] {
        guard !samples.isEmpty else {
            return []
        }
        let whisperKit = try await loadedModel()
        let decoding = Self.decodingOptions(
            for: options,
            promptTokens: Self.promptTokens(for: options.vocabulary, tokenizer: whisperKit.tokenizer)
        )
        let results = try await whisperKit.transcribe(audioArray: samples, decodeOptions: decoding)
        return Self.rawSegments(from: results.flatMap(\.segments))
    }

    public func load() async throws {
        _ = try await loadedModel()
    }

    /// Frees the model's memory. The next transcription loads it again.
    public func unload() async {
        await whisperKit?.unloadModels()
        whisperKit = nil
    }

    static func decodingOptions(for options: TranscriptionOptions, promptTokens: [Int]?) -> DecodingOptions {
        DecodingOptions(
            language: options.language,
            temperature: 0,
            temperatureIncrementOnFallback: 0.2,
            temperatureFallbackCount: 5,
            usePrefillPrompt: true,
            detectLanguage: options.language == nil,
            skipSpecialTokens: true,
            promptTokens: promptTokens,
            chunkingStrategy: .vad
        )
    }

    static func promptTokens(for vocabulary: [String], tokenizer: WhisperTokenizer?) -> [Int]? {
        let terms = vocabulary
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !terms.isEmpty, let tokenizer else {
            return nil
        }
        let specialTokenBegin = tokenizer.specialTokens.specialTokenBegin
        return tokenizer.encode(text: " " + terms.joined(separator: ", ")).filter { $0 < specialTokenBegin }
    }

    static func rawSegments(from segments: [TranscriptionSegment]) -> [RawSegment] {
        segments
            .map { segment in
                RawSegment(
                    startMs: Int((segment.start * 1000).rounded()),
                    endMs: Int((segment.end * 1000).rounded()),
                    text: segment.text.trimmingCharacters(in: .whitespacesAndNewlines),
                    avgLogprob: Double(segment.avgLogprob),
                    noSpeechProb: Double(segment.noSpeechProb)
                )
            }
            .sorted { $0.startMs < $1.startMs }
    }

    private func loadedModel() async throws -> WhisperKit {
        if let whisperKit {
            return whisperKit
        }
        guard FileManager.default.fileExists(atPath: modelFolder.path) else {
            throw WhisperKitTranscriberError.modelNotDownloaded(modelFolder.lastPathComponent)
        }
        let config = WhisperKitConfig(
            modelFolder: modelFolder.path,
            tokenizerFolder: tokenizerFolder,
            verbose: false,
            logLevel: .error,
            prewarm: false,
            load: true,
            download: false
        )
        let loaded = try await WhisperKit(config)
        whisperKit = loaded
        Log.transcription.notice("Loaded model \(self.modelFolder.lastPathComponent, privacy: .public)")
        return loaded
    }
}
