import XCTest
@testable import VoiceCore

final class TranscriptMergerTests: XCTestCase {
    private let merger = TranscriptMerger()

    private func raw(_ start: Int, _ end: Int, _ text: String) -> RawSegment {
        RawSegment(startMs: start, endMs: end, text: text)
    }

    func testLabelsAndOffsets() {
        let merged = merger.merge(
            mic: [raw(0, 1000, "Hi there")],
            system: [raw(500, 1500, "Good morning")],
            micOffsetMs: 250,
            systemOffsetMs: 4000
        )
        XCTAssertEqual(merged, [
            TranscriptSegment(speaker: "You", startMs: 250, endMs: 1250, text: "Hi there"),
            TranscriptSegment(speaker: "Others", startMs: 4500, endMs: 5500, text: "Good morning")
        ])
    }

    func testSortsByStartAcrossTracks() {
        let merged = merger.merge(
            mic: [raw(3000, 4000, "Second"), raw(9000, 9500, "Fourth")],
            system: [raw(0, 2000, "First"), raw(5000, 8000, "Third")]
        )
        XCTAssertEqual(merged.map(\.text), ["First", "Second", "Third", "Fourth"])
        XCTAssertEqual(merged.map(\.speaker), ["Others", "You", "Others", "You"])
    }

    func testOffsetsChangeTheOrder() {
        let merged = merger.merge(
            mic: [raw(0, 1000, "Mic line")],
            system: [raw(100, 900, "System line")],
            micOffsetMs: 500,
            systemOffsetMs: 0
        )
        XCTAssertEqual(merged.map(\.text), ["System line", "Mic line"])
    }

    func testEqualStartsPutOthersFirst() {
        let merged = merger.merge(mic: [raw(0, 500, "Yes")], system: [raw(0, 500, "Right?")])
        XCTAssertEqual(merged.map(\.speaker), ["Others", "You"])
    }

    func testEchoIsDropped() {
        let merged = merger.merge(
            mic: [raw(1100, 4100, "so the release is planned for next Friday")],
            system: [raw(1000, 4000, "So, the release is planned for next Friday.")]
        )
        XCTAssertEqual(merged.map(\.speaker), ["Others"])
    }

    func testEchoIsDetectedAfterOffsets() {
        let merged = merger.merge(
            mic: [raw(0, 3000, "the release is planned for next Friday")],
            system: [raw(5000, 8000, "The release is planned for next Friday")],
            micOffsetMs: 5000,
            systemOffsetMs: 0
        )
        XCTAssertEqual(merged.count, 1)
    }

    func testOverlapWithDifferentWordsIsKept() {
        let merged = merger.merge(
            mic: [raw(1000, 4000, "I disagree, we should wait for the audit")],
            system: [raw(1000, 4000, "So the release is planned for next Friday")]
        )
        XCTAssertEqual(merged.map(\.speaker), ["Others", "You"])
    }

    func testSameWordsAtADifferentTimeAreKept() {
        let merged = merger.merge(
            mic: [raw(10_000, 12_000, "sounds good to me")],
            system: [raw(1000, 3000, "sounds good to me")]
        )
        XCTAssertEqual(merged.count, 2)
    }

    func testThresholds() {
        let system = TranscriptSegment(speaker: "Others", startMs: 0, endMs: 1000, text: "a b c d e")
        let halfOverlap = TranscriptSegment(speaker: "You", startMs: 500, endMs: 1500, text: "a b c d e")
        let lessOverlap = TranscriptSegment(speaker: "You", startMs: 510, endMs: 1510, text: "a b c d e")
        XCTAssertTrue(merger.isEcho(mic: halfOverlap, system: system))
        XCTAssertFalse(merger.isEcho(mic: lessOverlap, system: system))

        XCTAssertEqual(TranscriptMerger.jaccard("a b c", "A, b! c."), 1)
        XCTAssertEqual(TranscriptMerger.jaccard("a b c d", "a b c e"), 0.6, accuracy: 0.0001)
        XCTAssertEqual(TranscriptMerger.jaccard("a b", "c d"), 0)
        XCTAssertEqual(TranscriptMerger.jaccard("", ""), 0)
        let similar = TranscriptSegment(speaker: "You", startMs: 0, endMs: 1000, text: "a b c f")
        let different = TranscriptSegment(speaker: "You", startMs: 0, endMs: 1000, text: "a b f g")
        let reference = TranscriptSegment(speaker: "Others", startMs: 0, endMs: 1000, text: "a b c e")
        XCTAssertTrue(merger.isEcho(mic: similar, system: reference))
        XCTAssertFalse(merger.isEcho(mic: different, system: reference))
    }
}
