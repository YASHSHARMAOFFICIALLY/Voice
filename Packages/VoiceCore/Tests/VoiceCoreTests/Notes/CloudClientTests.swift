import XCTest
@testable import VoiceCore

final class CloudClientTests: XCTestCase {
    private let request = LLMRequest(
        system: "You write notes.",
        user: "Summarize this.",
        maxTokens: 900,
        temperature: 0.3,
        wantsJSON: true
    )

    private func assertThrows(
        _ expected: LLMError,
        _ client: LLMClient,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async {
        do {
            _ = try await client.complete(request)
            XCTFail("expected \(expected)", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? LLMError, expected, file: file, line: line)
        }
    }

    // MARK: Anthropic

    func testAnthropicRequestShapeAndParsing() async throws {
        let session = StubURLProtocol.respond(
            json: #"{"content":[{"type":"text","text":"Hello "},{"type":"text","text":"there"}]}"#
        )
        let client = AnthropicClient(apiKey: "sk-ant-test", session: session)
        let text = try await client.complete(request)
        XCTAssertEqual(text, "Hello there")

        let sent = try XCTUnwrap(StubURLProtocol.requests.first)
        XCTAssertEqual(sent.url?.absoluteString, "https://api.anthropic.com/v1/messages")
        XCTAssertEqual(sent.httpMethod, "POST")
        XCTAssertEqual(sent.value(forHTTPHeaderField: "x-api-key"), "sk-ant-test")
        XCTAssertEqual(sent.value(forHTTPHeaderField: "anthropic-version"), "2023-06-01")
        XCTAssertEqual(sent.value(forHTTPHeaderField: "content-type"), "application/json")
        XCTAssertEqual(sent.timeoutInterval, 60)
        let body = StubURLProtocol.body(of: sent)
        XCTAssertEqual(body["model"] as? String, "claude-sonnet-5-5")
        XCTAssertEqual(body["max_tokens"] as? Int, 900)
        XCTAssertEqual(body["temperature"] as? Double, 0.3)
        XCTAssertEqual(body["system"] as? String, "You write notes.")
        let messages = try XCTUnwrap(body["messages"] as? [[String: String]])
        XCTAssertEqual(messages, [["role": "user", "content": "Summarize this."]])
    }

    func testAnthropicErrorMapping() async {
        await assertThrows(
            .auth,
            AnthropicClient(apiKey: "k", session: StubURLProtocol.respond(status: 401, json: "{}"))
        )
        await assertThrows(
            .rateLimited,
            AnthropicClient(apiKey: "k", session: StubURLProtocol.respond(status: 429, json: "{}"))
        )
        await assertThrows(
            .badResponse("HTTP 500"),
            AnthropicClient(apiKey: "k", session: StubURLProtocol.respond(status: 500, json: "{}"))
        )
        await assertThrows(
            .badResponse("could not decode the message"),
            AnthropicClient(apiKey: "k", session: StubURLProtocol.respond(json: "not json"))
        )
    }

    func testNetworkFailureIsMapped() async {
        let session = StubURLProtocol.session { _ in
            StubURLProtocol.Stub(error: URLError(.notConnectedToInternet))
        }
        do {
            _ = try await AnthropicClient(apiKey: "k", session: session).complete(request)
            XCTFail("expected a network error")
        } catch let error as LLMError {
            guard case .network = error else {
                return XCTFail("expected .network, got \(error)")
            }
        } catch {
            XCTFail("unexpected \(error)")
        }
    }

    // MARK: OpenAI

    func testOpenAIRequestShapeAndParsing() async throws {
        let session = StubURLProtocol.respond(
            json: #"{"choices":[{"message":{"role":"assistant","content":"{\"ok\":true}"}}]}"#
        )
        let client = OpenAIClient(apiKey: "sk-test", model: "gpt-4o-mini", session: session)
        let text = try await client.complete(request)
        XCTAssertEqual(text, #"{"ok":true}"#)

        let sent = try XCTUnwrap(StubURLProtocol.requests.first)
        XCTAssertEqual(sent.url?.absoluteString, "https://api.openai.com/v1/chat/completions")
        XCTAssertEqual(sent.httpMethod, "POST")
        XCTAssertEqual(sent.value(forHTTPHeaderField: "authorization"), "Bearer sk-test")
        XCTAssertEqual(sent.timeoutInterval, 60)
        let body = StubURLProtocol.body(of: sent)
        XCTAssertEqual(body["model"] as? String, "gpt-4o-mini")
        XCTAssertEqual(body["max_completion_tokens"] as? Int, 900)
        XCTAssertEqual(body["temperature"] as? Double, 0.3)
        XCTAssertEqual(body["response_format"] as? [String: String], ["type": "json_object"])
        let messages = try XCTUnwrap(body["messages"] as? [[String: String]])
        XCTAssertEqual(messages, [
            ["role": "system", "content": "You write notes."],
            ["role": "user", "content": "Summarize this."]
        ])
    }

    func testOpenAIOmitsJSONModeAndTemperatureWhenNotApplicable() async throws {
        let session = StubURLProtocol.respond(json: #"{"choices":[{"message":{"content":"hi"}}]}"#)
        var plain = request
        plain.wantsJSON = false
        _ = try await OpenAIClient(apiKey: "k", session: session).complete(plain)
        let body = StubURLProtocol.body(of: try XCTUnwrap(StubURLProtocol.requests.first))
        XCTAssertEqual(body["model"] as? String, "gpt-5-mini")
        XCTAssertNil(body["response_format"])
        XCTAssertNil(body["temperature"], "GPT-5 models accept only the default temperature")
    }

    func testOpenAIErrorMapping() async {
        await assertThrows(
            .auth,
            OpenAIClient(apiKey: "k", session: StubURLProtocol.respond(status: 401, json: "{}"))
        )
        await assertThrows(
            .rateLimited, OpenAIClient(apiKey: "k", session: StubURLProtocol.respond(status: 429, json: "{}"))
        )
        await assertThrows(
            .badResponse("the completion had no text"),
            OpenAIClient(apiKey: "k", session: StubURLProtocol.respond(json: #"{"choices":[]}"#))
        )
    }
}
