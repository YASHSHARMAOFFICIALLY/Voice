import Foundation
import HuggingFace
import VoiceCore

enum HubLLMDownloaderError: LocalizedError {
    case invalidRepo(String)

    var errorDescription: String? {
        switch self {
        case .invalidRepo(let repo):
            return "\(repo) is not a valid model repository."
        }
    }
}

/// Downloads an MLX model from Hugging Face into the app's own folder. The request names the
/// model only; it carries no user content.
struct HubLLMDownloader: LLMModelDownloading {
    static let patterns = ["*.json", "*.safetensors", "*.jinja", "*.txt", "*.model"]

    func download(
        repo: String,
        to folder: URL,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws {
        guard let repoID = Repo.ID(rawValue: repo) else {
            throw HubLLMDownloaderError.invalidRepo(repo)
        }
        _ = try await HubClient().downloadSnapshot(
            of: repoID,
            to: folder,
            matching: Self.patterns,
            progressHandler: { value in
                progress(value.fractionCompleted)
            }
        )
    }
}
