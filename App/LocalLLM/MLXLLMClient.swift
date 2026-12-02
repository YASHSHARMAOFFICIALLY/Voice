import Foundation
import HuggingFace
import MLXHuggingFace
import MLXLLM
import MLXLMCommon
import Tokenizers
import VoiceCore

enum MLXLLMError: LocalizedError {
    case modelMissing(String)

    var errorDescription: String? {
        switch self {
        case .modelMissing(let name):
            return "The notes model \(name) is not downloaded."
        }
    }
}

/// Runs a local MLX model from a folder on disk. Nothing is sent over the network: the model is
/// loaded from `Models/llm/<repo>` and never downloaded here.
///
/// MLX needs Metal shaders that only Xcode builds, so this lives in the app target behind
/// VoiceCore's `LLMClient`.
actor MLXLLMClient: LLMClient {
    static let defaultRepo = "mlx-community/Qwen3-4B-Instruct-2507-4bit"
    static let fallbackRepo = "mlx-community/Llama-3.2-3B-Instruct-4bit"
    static let temperature: Float = 0.2

    private let directory: URL
    private var container: ModelContainer?

    init(directory: URL) {
        self.directory = directory
    }

    /// `Models/llm/<org>/<name>` under the data root.
    static func directory(for repo: String, paths: AppPaths) -> URL {
        paths.llmModelsDir.appendingPathComponent(repo, isDirectory: true)
    }

    static func defaultDirectory(paths: AppPaths) -> URL {
        directory(for: defaultRepo, paths: paths)
    }

    var isLoaded: Bool {
        container != nil
    }

    func complete(_ request: LLMRequest) async throws -> String {
        let container = try await loadIfNeeded()
        // A fresh session per request: no chat history carries over between meetings.
        let session = ChatSession(
            container,
            instructions: request.system,
            generateParameters: GenerateParameters(
                maxTokens: max(1, request.maxTokens),
                temperature: Self.temperature
            )
        )
        let reply = try await session.respond(to: request.user)
        return reply.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Frees the model's memory. The next `complete` loads it again.
    func unload() {
        container = nil
        Log.notes.notice("Local LLM unloaded")
    }

    private func loadIfNeeded() async throws -> ModelContainer {
        if let container {
            return container
        }
        let config = directory.appendingPathComponent("config.json")
        guard FileManager.default.fileExists(atPath: config.path) else {
            throw MLXLLMError.modelMissing(directory.lastPathComponent)
        }
        let loaded = try await loadModelContainer(from: directory, using: #huggingFaceTokenizerLoader())
        container = loaded
        Log.notes.notice("Local LLM loaded")
        return loaded
    }
}
