import Foundation

public struct LLMRequest: Equatable, Sendable {
    public var system: String
    public var user: String
    public var maxTokens: Int
    public var temperature: Double
    public var wantsJSON: Bool

    public init(
        system: String,
        user: String,
        maxTokens: Int = 2000,
        temperature: Double = 0.2,
        wantsJSON: Bool = false
    ) {
        self.system = system
        self.user = user
        self.maxTokens = maxTokens
        self.temperature = temperature
        self.wantsJSON = wantsJSON
    }
}

/// A language model that completes one prompt. Implemented by the cloud clients here and by the
/// MLX client in the app target.
public protocol LLMClient: Sendable {
    func complete(_ request: LLMRequest) async throws -> String
}

public enum LLMError: Error, Equatable, LocalizedError {
    /// The key was rejected (HTTP 401 or 403).
    case auth
    /// HTTP 429.
    case rateLimited
    case network(String)
    /// Any other HTTP status, or a body that could not be read.
    case badResponse(String)

    public var errorDescription: String? {
        switch self {
        case .auth:
            return "The API key was rejected."
        case .rateLimited:
            return "The provider's rate limit was reached. Try again in a minute."
        case .network(let reason):
            return "Network error: \(reason)"
        case .badResponse(let reason):
            return "Unexpected response: \(reason)"
        }
    }
}

/// The HTTP work the cloud clients share. Request and response bodies are never logged: they
/// hold transcript text.
enum LLMHTTP {
    static let timeout: TimeInterval = 60

    static func send(_ request: URLRequest, session: URLSession) async throws -> Data {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw LLMError.network(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else {
            throw LLMError.badResponse("not an HTTP response")
        }
        switch http.statusCode {
        case 200..<300:
            return data
        case 401, 403:
            throw LLMError.auth
        case 429:
            throw LLMError.rateLimited
        default:
            throw LLMError.badResponse("HTTP \(http.statusCode)")
        }
    }

    static func jsonRequest(url: URL, headers: [String: String], body: [String: Any]) throws -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        for (name, value) in headers {
            request.setValue(value, forHTTPHeaderField: name)
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        return request
    }
}
