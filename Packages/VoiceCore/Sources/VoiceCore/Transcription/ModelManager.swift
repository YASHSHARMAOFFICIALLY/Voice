import Foundation
import WhisperKit

/// A Whisper model the app knows how to download and run.
public struct WhisperVariant: Equatable, Hashable, Sendable, Identifiable {
    /// The folder name in the `argmaxinc/whisperkit-coreml` repository.
    public let name: String
    public let displayName: String
    /// Download size in bytes.
    public let sizeBytes: Int64

    public var id: String { name }

    public var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file)
    }

    public static let turbo = WhisperVariant(
        name: "openai_whisper-large-v3-v20240930_turbo_632MB",
        displayName: "Large v3 Turbo (best accuracy)",
        sizeBytes: 645_668_913
    )
    public static let small = WhisperVariant(
        name: "openai_whisper-small",
        displayName: "Small (for 8 GB Macs)",
        sizeBytes: 486_487_465
    )
    /// Used only by integration tests.
    public static let tiny = WhisperVariant(
        name: "openai_whisper-tiny",
        displayName: "Tiny (testing only)",
        sizeBytes: 76_635_397
    )

    public static let selectable: [WhisperVariant] = [.turbo, .small]
    public static let all: [WhisperVariant] = [.turbo, .small, .tiny]

    public static func named(_ name: String) -> WhisperVariant? {
        all.first { $0.name == name }
    }
}

/// A local notes model from the `mlx-community` organization on Hugging Face.
public struct LLMVariant: Equatable, Hashable, Sendable, Identifiable {
    /// The Hugging Face repository, for example `mlx-community/Llama-3.2-3B-Instruct-4bit`.
    public let repo: String
    public let displayName: String
    /// Approximate download size.
    public let sizeBytes: Int64

    public var id: String { repo }

    public var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file)
    }

    public static let qwen = LLMVariant(
        repo: "mlx-community/Qwen3-4B-Instruct-2507-4bit",
        displayName: "Qwen3 4B",
        sizeBytes: 2_300_000_000
    )
    public static let llama = LLMVariant(
        repo: "mlx-community/Llama-3.2-3B-Instruct-4bit",
        displayName: "Llama 3.2 3B",
        sizeBytes: 1_800_000_000
    )
    public static let all: [LLMVariant] = [.qwen, .llama]

    public static func named(_ repo: String) -> LLMVariant? {
        all.first { $0.repo == repo }
    }
}

/// Downloads every file of a Hugging Face model repository into `folder`. The app target
/// implements this with the MLX hub client; the request carries no user content.
public protocol LLMModelDownloading: Sendable {
    func download(
        repo: String,
        to folder: URL,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws
}

/// Downloads one model variant into `downloadBase` and returns the model folder.
public protocol WhisperModelDownloading: Sendable {
    func download(
        variant: String,
        downloadBase: URL,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> URL
}

/// Downloads from Hugging Face through WhisperKit. This is the only network call the app makes for
/// transcription, and it carries no user content.
public struct WhisperKitDownloader: WhisperModelDownloading {
    public init() {}

    public func download(
        variant: String,
        downloadBase: URL,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
        let folder = try await WhisperKit.download(variant: variant, downloadBase: downloadBase) { value in
            progress(value.fractionCompleted)
        }
        // Fetch the tokenizer now, so that loading the model later needs no network.
        _ = try await ModelUtilities.loadTokenizer(
            for: Self.tokenizerVariant(for: variant),
            tokenizerFolder: downloadBase
        )
        return folder
    }

    static func tokenizerVariant(for variant: String) -> ModelVariant {
        if variant.contains("large-v3") {
            return .largev3
        }
        return variant.contains("tiny") ? .tiny : .small
    }
}

/// Tracks which Whisper models are on disk under `Models/whisper`, downloads and deletes them, and
/// stores which one is selected.
public final class ModelManager: @unchecked Sendable {
    public static let selectedVariantKey = SettingsKeys.whisperVariant
    public static let repoPath = "models/argmaxinc/whisperkit-coreml"
    static let completeMarker = ".voice-download-complete"
    static let requiredItems = ["AudioEncoder.mlmodelc", "TextDecoder.mlmodelc", "MelSpectrogram.mlmodelc"]
    static let turboMinimumMemory: UInt64 = 16 * 1024 * 1024 * 1024

    private let paths: AppPaths
    private let defaults: UserDefaults
    private let downloader: WhisperModelDownloading
    private let physicalMemory: UInt64
    private let llmDownloader: LLMModelDownloading?

    public static let selectedLLMKey = SettingsKeys.llmVariant
    static let llmRequiredItems = ["config.json", "tokenizer.json"]

    public init(
        paths: AppPaths,
        defaults: UserDefaults = .standard,
        downloader: WhisperModelDownloading = WhisperKitDownloader(),
        physicalMemory: UInt64 = ProcessInfo.processInfo.physicalMemory,
        llmDownloader: LLMModelDownloading? = nil
    ) {
        self.paths = paths
        self.defaults = defaults
        self.downloader = downloader
        self.physicalMemory = physicalMemory
        self.llmDownloader = llmDownloader
    }

    /// 16 GB or more gets the turbo model; smaller Macs get `small`.
    public static func defaultVariant(physicalMemory: UInt64) -> WhisperVariant {
        physicalMemory >= turboMinimumMemory ? .turbo : .small
    }

    public var knownVariants: [WhisperVariant] {
        WhisperVariant.selectable
    }

    public var defaultVariant: WhisperVariant {
        Self.defaultVariant(physicalMemory: physicalMemory)
    }

    /// The user's choice, or the RAM-based default when nothing valid is stored.
    public var selectedVariant: WhisperVariant {
        get {
            defaults.string(forKey: Self.selectedVariantKey).flatMap(WhisperVariant.named) ?? defaultVariant
        }
        set {
            defaults.set(newValue.name, forKey: Self.selectedVariantKey)
        }
    }

    public func modelFolder(_ variant: WhisperVariant) -> URL {
        paths.whisperModelsDir
            .appendingPathComponent(Self.repoPath, isDirectory: true)
            .appendingPathComponent(variant.name, isDirectory: true)
    }

    /// True once a download has finished and the CoreML bundles are still on disk.
    public func isDownloaded(_ variant: WhisperVariant) -> Bool {
        let folder = modelFolder(variant)
        let files = FileManager.default
        return ([Self.completeMarker] + Self.requiredItems).allSatisfy { item in
            files.fileExists(atPath: folder.appendingPathComponent(item).path)
        }
    }

    /// Downloads the variant. Files already fetched by an earlier, cancelled attempt are reused.
    @discardableResult
    public func download(
        _ variant: WhisperVariant,
        progress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws -> URL {
        let base = try paths.ensure(paths.whisperModelsDir)
        _ = try await downloader.download(variant: variant.name, downloadBase: base, progress: progress)
        try Task.checkCancellation()
        let folder = modelFolder(variant)
        let marker = folder.appendingPathComponent(Self.completeMarker)
        try Data().write(to: marker)
        Log.transcription.notice("Downloaded model \(variant.name, privacy: .public)")
        return folder
    }

    public func delete(_ variant: WhisperVariant) throws {
        let folder = modelFolder(variant)
        guard FileManager.default.fileExists(atPath: folder.path) else {
            return
        }
        try FileManager.default.removeItem(at: folder)
    }

    // MARK: Notes model (local LLM)

    /// 16 GB or more gets Qwen3 4B; smaller Macs get the lighter Llama 3.2 3B.
    public static func defaultLLMVariant(physicalMemory: UInt64) -> LLMVariant {
        physicalMemory >= turboMinimumMemory ? .qwen : .llama
    }

    public var defaultLLMVariant: LLMVariant {
        Self.defaultLLMVariant(physicalMemory: physicalMemory)
    }

    public var selectedLLMVariant: LLMVariant {
        get {
            defaults.string(forKey: Self.selectedLLMKey).flatMap(LLMVariant.named) ?? defaultLLMVariant
        }
        set {
            defaults.set(newValue.repo, forKey: Self.selectedLLMKey)
        }
    }

    /// `Models/llm/<org>/<name>`.
    public func llmFolder(_ variant: LLMVariant) -> URL {
        paths.llmModelsDir.appendingPathComponent(variant.repo, isDirectory: true)
    }

    /// True once a download has finished, the config and tokenizer are on disk, and there is at
    /// least one weights file.
    public func isLLMDownloaded(_ variant: LLMVariant) -> Bool {
        let folder = llmFolder(variant)
        let files = FileManager.default
        let hasRequired = ([Self.completeMarker] + Self.llmRequiredItems).allSatisfy { item in
            files.fileExists(atPath: folder.appendingPathComponent(item).path)
        }
        let contents = (try? files.contentsOfDirectory(atPath: folder.path)) ?? []
        return hasRequired && contents.contains { $0.hasSuffix(".safetensors") }
    }

    /// Downloads the notes model. Files already fetched by an earlier attempt are reused.
    @discardableResult
    public func downloadLLM(
        _ variant: LLMVariant,
        progress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws -> URL {
        guard let llmDownloader else {
            throw ModelManagerError.noLLMDownloader
        }
        let folder = try paths.ensure(llmFolder(variant))
        try await llmDownloader.download(repo: variant.repo, to: folder, progress: progress)
        try Task.checkCancellation()
        try Data().write(to: folder.appendingPathComponent(Self.completeMarker))
        Log.notes.notice("Downloaded notes model \(variant.repo, privacy: .public)")
        return folder
    }

    public func deleteLLM(_ variant: LLMVariant) throws {
        let folder = llmFolder(variant)
        guard FileManager.default.fileExists(atPath: folder.path) else {
            return
        }
        try FileManager.default.removeItem(at: folder)
    }
}

public enum ModelManagerError: Error, Equatable {
    case noLLMDownloader
}
