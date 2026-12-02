import Foundation

/// OpenAI Chat Completions API, called with the user's own key. Used only when the user enabled it.
public struct OpenAIClient: LLMClient {
    public static let endpoint = URL(string: "https://api.openai.com/v1/chat/completions")!
    public static let defaultModel = "gpt-5-mini"

    private let apiKey: String
    private let model: String
    private let session: URLSession

    public init(apiKey: String, model: String = OpenAIClient.defaultModel, session: URLSession = .shared) {
        self.apiKey = apiKey
        self.model = model
        self.session = session
    }

    public func complete(_ request: LLMRequest) async throws -> String {
        var body: [String: Any] = [
            "model": model,
            "max_completion_tokens": request.maxTokens,
            "messages": [
                ["role": "system", "content": request.system],
                ["role": "user", "content": request.user]
            ]
        ]
        if Self.acceptsTemperature(model) {
            body["temperature"] = request.temperature
        }
        if request.wantsJSON {
            body["response_format"] = ["type": "json_object"]
        }
        let urlRequest = try LLMHTTP.jsonRequest(
            url: Self.endpoint,
            headers: ["authorization": "Bearer \(apiKey)"],
            body: body
        )
        let data = try await LLMHTTP.send(urlRequest, session: session)
        guard let reply = try? JSONDecoder().decode(Completion.self, from: data) else {
            throw LLMError.badResponse("could not decode the completion")
        }
        guard let text = reply.choices.first?.message.content, !text.isEmpty else {
            throw LLMError.badResponse("the completion had no text")
        }
        return text
    }

    /// Reasoning models (the GPT-5 and o-series) accept only the default temperature, so it is
    /// left out for them.
    static func acceptsTemperature(_ model: String) -> Bool {
        let name = model.lowercased()
        let isReasoning = name.hasPrefix("gpt-5") || name.hasPrefix("o1") || name.hasPrefix("o3")
            || name.hasPrefix("o4")
        return !isReasoning
    }

}

private struct Completion: Decodable {
    let choices: [Choice]
}

private struct Choice: Decodable {
    let message: ChoiceMessage
}

private struct ChoiceMessage: Decodable {
    let content: String?
}
