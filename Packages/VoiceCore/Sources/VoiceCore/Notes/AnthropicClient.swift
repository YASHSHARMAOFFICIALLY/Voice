import Foundation

/// Anthropic Messages API, called with the user's own key. Used only when the user enabled it.
public struct AnthropicClient: LLMClient {
    public static let endpoint = URL(string: "https://api.anthropic.com/v1/messages")!
    public static let apiVersion = "2023-06-01"
    public static let defaultNotesModel = "claude-sonnet-5-5"
    public static let defaultRewriteModel = "claude-haiku-5-5"

    private let apiKey: String
    private let model: String
    private let session: URLSession

    public init(
        apiKey: String,
        model: String = AnthropicClient.defaultNotesModel,
        session: URLSession = .shared
    ) {
        self.apiKey = apiKey
        self.model = model
        self.session = session
    }

    public func complete(_ request: LLMRequest) async throws -> String {
        // The Messages API has no JSON mode; the prompt asks for JSON and NotesParser extracts it.
        let body: [String: Any] = [
            "model": model,
            "max_tokens": request.maxTokens,
            "temperature": request.temperature,
            "system": request.system,
            "messages": [["role": "user", "content": request.user]]
        ]
        let urlRequest = try LLMHTTP.jsonRequest(
            url: Self.endpoint,
            headers: ["x-api-key": apiKey, "anthropic-version": Self.apiVersion],
            body: body
        )
        let data = try await LLMHTTP.send(urlRequest, session: session)
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data) else {
            throw LLMError.badResponse("could not decode the message")
        }
        let text = reply.content.compactMap(\.text).joined()
        guard !text.isEmpty else {
            throw LLMError.badResponse("the message had no text")
        }
        return text
    }

}

private struct Reply: Decodable {
    let content: [Block]
}

private struct Block: Decodable {
    let type: String
    let text: String?
}
