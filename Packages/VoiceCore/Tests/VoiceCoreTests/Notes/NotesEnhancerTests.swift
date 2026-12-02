import XCTest
@testable import VoiceCore

final class NotesEnhancerTests: XCTestCase {
    private let userNotes = "budget over\n\n  ask Priya re: travel\nship friday"

    private let segments = [
        TranscriptSegment(speaker: "You", startMs: 0, endMs: 4000, text: "We are 12 percent over."),
        TranscriptSegment(speaker: "Others", startMs: 5000, endMs: 9000, text: "Priya owns travel.")
    ]

    func testAllUserLinesPreservedKeepsTheReply() async throws {
        let reply = """
            budget over
            - 12 percent over for Q3
              ask Priya re: travel
            - Priya owns the travel numbers
            ship friday

            ## Also discussed
            - Hiring freeze
            """
        let client = FakeLLMClient([reply])
        let enhancer = NotesEnhancer(client: client)
        let enhanced = try await enhancer.enhance(userNotes: userNotes, segments: segments)
        XCTAssertEqual(enhanced, reply)
        XCTAssertTrue(NoteDiff.missingUserLines(in: enhanced, userNotes: userNotes).isEmpty)
        let request = try XCTUnwrap(client.requests.first)
        XCTAssertEqual(request.system, Prompts.enhanceSystem)
        XCTAssertFalse(request.wantsJSON)
        let expectedStart = "Rough notes:\n\(userNotes)\n\nTranscript:\n[00:00] You: We are"
        XCTAssertTrue(request.user.hasPrefix(expectedStart))
    }

    func testFallbackWhenTheLLMDropsOrRewordsALine() async throws {
        let reply = """
            Budget is over
            - 12 percent over for Q3
            ask Priya re: travel
            - Priya owns the travel numbers
            """
        let client = FakeLLMClient([reply])
        let enhancer = NotesEnhancer(client: client)
        let enhanced = try await enhancer.enhance(userNotes: userNotes, segments: segments)
        XCTAssertEqual(
            enhanced,
            """
            budget over

              ask Priya re: travel
            ship friday

            ## From the transcript
            Budget is over
            - 12 percent over for Q3
            - Priya owns the travel numbers
            """
        )
        XCTAssertTrue(NoteDiff.missingUserLines(in: enhanced, userNotes: userNotes).isEmpty)
    }

    func testFallbackWithNothingAddedIsJustTheUserNotes() {
        let notes = "budget over\nship friday"
        XCTAssertEqual(NotesEnhancer.validated("budget over", userNotes: notes), notes)
    }

    func testEmptyUserNotesSkipTheLLMCall() async throws {
        let client = FakeLLMClient(["should not be used"])
        let enhancer = NotesEnhancer(client: client)
        let empty = try await enhancer.enhance(userNotes: "", segments: segments)
        let blank = try await enhancer.enhance(userNotes: " \n\n\t", segments: segments)
        XCTAssertEqual(empty, "")
        XCTAssertEqual(blank, "")
        XCTAssertTrue(client.requests.isEmpty)
    }

    func testFencedReplyIsUnwrapped() async throws {
        let client = FakeLLMClient(["```markdown\nship friday\n- on track\n```"])
        let enhancer = NotesEnhancer(client: client)
        let enhanced = try await enhancer.enhance(userNotes: "ship friday", segments: segments)
        XCTAssertEqual(enhanced, "ship friday\n- on track")
    }

    func testLongTranscriptUsesTheSummaryInstead() async throws {
        let client = FakeLLMClient(["ship friday", "ship friday"])
        let enhancer = NotesEnhancer(client: client, maxTranscriptTokens: 12)
        let notes = MeetingNotes(title: "Budget", summary: ["Over by 12 percent"])
        _ = try await enhancer.enhance(userNotes: "ship friday", segments: segments, notes: notes)
        _ = try await enhancer.enhance(userNotes: "ship friday", segments: segments)
        XCTAssertTrue(client.requests[0].user.contains("Summary of the meeting:\n{"))
        XCTAssertFalse(client.requests[0].user.contains("[00:00]"))
        XCTAssertTrue(client.requests[1].user.contains("Transcript:\n[00:00] You"))
        XCTAssertFalse(client.requests[1].user.contains("[00:05]"))
    }

    func testDiffMarksLinesThatAreNotUserLines() {
        let output = "budget over\n- 12 percent over\n\nship friday\n## Also discussed\n- Hiring freeze"
        XCTAssertEqual(
            NoteDiff.mark(output: output, userNotes: userNotes),
            [
                .init(text: "budget over", isAIAdded: false),
                .init(text: "- 12 percent over", isAIAdded: true),
                .init(text: "", isAIAdded: false),
                .init(text: "ship friday", isAIAdded: false),
                .init(text: "## Also discussed", isAIAdded: true),
                .init(text: "- Hiring freeze", isAIAdded: true)
            ]
        )
    }

    func testDiffCountsRepeatedUserLines() {
        let marked = NoteDiff.mark(output: "todo\ntodo\ntodo", userNotes: "todo\ntodo")
        XCTAssertEqual(marked.map(\.isAIAdded), [false, false, true])
        XCTAssertEqual(NoteDiff.missingUserLines(in: "todo", userNotes: "todo\ntodo"), ["todo"])
        XCTAssertEqual(NoteDiff.mark(output: "anything", userNotes: "").map(\.isAIAdded), [true])
    }
}
