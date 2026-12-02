import XCTest
@testable import VoiceCore

final class TranscriptChunkerTests: XCTestCase {
    private func segments(_ count: Int) -> [TranscriptSegment] {
        (0..<count).map { index in
            TranscriptSegment(
                speaker: index.isMultiple(of: 2) ? "You" : "Others",
                startMs: index * 7000,
                endMs: index * 7000 + 6000,
                text: "Point number \(index) about the budget "
                    + String(repeating: "and more ", count: index % 5)
            )
        }
    }

    func testLineFormat() {
        let segment = TranscriptSegment(
            speaker: "Others",
            startMs: 83_400,
            endMs: 90_000,
            text: " Hello there. "
        )
        XCTAssertEqual(TranscriptChunker.line(segment), "[01:23] Others: Hello there.")
        let late = TranscriptSegment(speaker: "You", startMs: 7_265_000, endMs: 7_270_000, text: "Bye")
        XCTAssertEqual(TranscriptChunker.line(late), "[121:05] You: Bye")
    }

    func testTokenEstimateIsCharactersOverFour() {
        XCTAssertEqual(TranscriptChunker.estimatedTokens(""), 0)
        XCTAssertEqual(TranscriptChunker.estimatedTokens("abcd"), 1)
        XCTAssertEqual(TranscriptChunker.estimatedTokens("abcde"), 2)
        XCTAssertEqual(TranscriptChunker.cloudMaxTokens, 6000)
        XCTAssertEqual(TranscriptChunker.localMaxTokens, 2500)
    }

    func testShortTranscriptIsOneChunk() {
        let all = segments(5)
        XCTAssertEqual(TranscriptChunker.chunks(all, maxTokens: 2500), [TranscriptChunker.format(all)])
        XCTAssertEqual(TranscriptChunker.chunks([], maxTokens: 2500), [])
    }

    func testEveryChunkIsWithinBudget() {
        let chunks = TranscriptChunker.chunks(segments(200), maxTokens: 100)
        XCTAssertGreaterThan(chunks.count, 10)
        for chunk in chunks {
            XCTAssertLessThanOrEqual(TranscriptChunker.estimatedTokens(chunk), 100)
        }
    }

    func testNoSegmentIsSplitAcrossChunks() {
        let all = segments(200)
        let lines = Set(all.map(TranscriptChunker.line))
        let chunks = TranscriptChunker.chunks(all, maxTokens: 100)
        let chunkLines = chunks.flatMap { $0.components(separatedBy: "\n") }
        XCTAssertEqual(chunkLines.count, all.count)
        XCTAssertTrue(chunkLines.allSatisfy(lines.contains))
    }

    func testChunksConcatenateBackToTheFullText() {
        let all = segments(200)
        for budget in [30, 100, 2500] {
            let chunks = TranscriptChunker.chunks(all, maxTokens: budget)
            XCTAssertEqual(chunks.joined(separator: "\n"), TranscriptChunker.format(all))
        }
    }

    func testOversizedSegmentGetsItsOwnChunk() {
        var all = segments(3)
        all[1].text = String(repeating: "long ", count: 200)
        let chunks = TranscriptChunker.chunks(all, maxTokens: 50)
        XCTAssertEqual(chunks, all.map(TranscriptChunker.line))
    }
}
