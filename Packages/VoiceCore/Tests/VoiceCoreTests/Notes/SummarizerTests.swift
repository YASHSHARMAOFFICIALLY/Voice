import XCTest
@testable import VoiceCore

final class SummarizerTests: XCTestCase {
    private func json(_ title: String, summary: [String] = ["A point"]) -> String {
        let points = summary.map { "\"\($0)\"" }.joined(separator: ",")
        return #"{"title": "\#(title)", "summary": [\#(points)], "decisions": [], "actionItems": []}"#
    }

    /// Three segments of about 100 characters each: one chunk at 2500 tokens, three at 30.
    private var segments: [TranscriptSegment] {
        (0..<3).map { index in
            TranscriptSegment(
                speaker: "You",
                startMs: index * 60_000,
                endMs: index * 60_000 + 5000,
                text: "Topic \(index): " + String(repeating: "words ", count: 14)
            )
        }
    }

    func testOneChunkMakesOneCall() async throws {
        let client = FakeLLMClient([json("Budget")])
        let notes = try await Summarizer(client: client).summarize(segments)
        XCTAssertEqual(notes.title, "Budget")
        XCTAssertEqual(client.requests.count, 1)
        let request = try XCTUnwrap(client.requests.first)
        XCTAssertEqual(request.system, Prompts.notesSystem)
        XCTAssertEqual(request.user, "Transcript:\n" + TranscriptChunker.format(segments))
        XCTAssertTrue(request.wantsJSON)
        XCTAssertEqual(request.temperature, 0.2)
    }

    func testThreeChunksMakeFourCallsAndTheNotesComeFromTheReduce() async throws {
        let client = FakeLLMClient([json("Part A"), json("Part B"), json("Part C"), json("Whole meeting")])
        let notes = try await Summarizer(client: client, maxChunkTokens: 30).summarize(segments)
        XCTAssertEqual(notes, MeetingNotes(title: "Whole meeting", summary: ["A point"]))
        let requests = client.requests
        XCTAssertEqual(requests.count, 4)
        XCTAssertEqual(requests.prefix(3).map(\.system), Array(repeating: Prompts.mapSystem, count: 3))
        XCTAssertTrue(requests[0].user.hasPrefix("Part 1 of 3 of the transcript:\n[00:00] You: Topic 0"))
        XCTAssertTrue(requests[2].user.hasPrefix("Part 3 of 3 of the transcript:\n[02:00] You: Topic 2"))
        XCTAssertEqual(requests[3].system, Prompts.reduceSystem)
        for title in ["Part A", "Part B", "Part C"] {
            XCTAssertTrue(requests[3].user.contains("\"title\":\"\(title)\""), requests[3].user)
        }
        XCTAssertFalse(requests[3].user.contains("Topic 0"), "the reduce step must not resend the transcript")
    }

    func testParseFailureTriggersExactlyOneRetry() async throws {
        let client = FakeLLMClient(["Sorry, here you go: not json", json("Second try")])
        let notes = try await Summarizer(client: client).summarize(segments)
        XCTAssertEqual(notes.title, "Second try")
        XCTAssertEqual(client.requests.count, 2)
        XCTAssertTrue(client.requests[1].user.hasPrefix(client.requests[0].user))
        XCTAssertTrue(client.requests[1].user.contains("The reply contained no JSON object."))
    }

    func testSecondParseFailureThrowsWithoutAThirdCall() async {
        let client = FakeLLMClient(["nope", #"{"title": ""}"#, json("never used")])
        do {
            _ = try await Summarizer(client: client).summarize(segments)
            XCTFail("Expected a parse error")
        } catch {
            XCTAssertEqual((error as? NotesParseError)?.reason, #""title" must not be empty."#)
        }
        XCTAssertEqual(client.requests.count, 2)
    }

    func testRetryInTheMapStepCountsOnce() async throws {
        let replies = [json("Part A"), "garbage", json("Part B"), json("Part C"), json("Whole")]
        let client = FakeLLMClient(replies)
        let notes = try await Summarizer(client: client, maxChunkTokens: 30).summarize(segments)
        XCTAssertEqual(notes.title, "Whole")
        XCTAssertEqual(client.requests.count, 5)
    }

    func testClientErrorsAreNotRetried() async {
        let client = FakeLLMClient(results: [.failure(LLMError.rateLimited), .success(json("unused"))])
        do {
            _ = try await Summarizer(client: client).summarize(segments)
            XCTFail("Expected an error")
        } catch {
            XCTAssertEqual(error as? LLMError, .rateLimited)
        }
        XCTAssertEqual(client.requests.count, 1)
    }

    func testEmptyTranscriptThrowsWithoutCalling() async {
        let client = FakeLLMClient([])
        do {
            _ = try await Summarizer(client: client).summarize([])
            XCTFail("Expected an error")
        } catch {
            XCTAssertEqual(error as? SummarizerError, .emptyTranscript)
        }
        XCTAssertTrue(client.requests.isEmpty)
    }

    func testPromptsCarryTheRules() {
        XCTAssertEqual(Prompts.promptVersion, 1)
        for prompt in [Prompts.notesSystem, Prompts.mapSystem, Prompts.reduceSystem] {
            XCTAssertTrue(prompt.contains("same language as the transcript"))
            XCTAssertTrue(prompt.contains("Do not invent"))
            XCTAssertTrue(prompt.contains("says aloud who will do it"))
            XCTAssertTrue(prompt.contains("\"actionItems\""))
        }
    }
}
