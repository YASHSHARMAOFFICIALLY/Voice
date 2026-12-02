import XCTest
@testable import VoiceCore

final class SpeakerLabelerTests: XCTestCase {
    private func others(_ start: Int, _ end: Int) -> TranscriptSegment {
        TranscriptSegment(speaker: "Others", startMs: start, endMs: end, text: "text \(start)")
    }

    private func span(_ speaker: String, _ start: Int, _ end: Int) -> DiarizationSpan {
        DiarizationSpan(speakerID: speaker, startMs: start, endMs: end)
    }

    func testOthersTakeTheSpeakerWithTheLargestOverlap() {
        let segments = [others(0, 4000), others(4000, 9000), others(9000, 12_000)]
        let spans = [span("b", 0, 3500), span("a", 3500, 9500), span("b", 9500, 12_000)]
        let labeled = SpeakerLabeler.relabel(segments, spans: spans)
        XCTAssertEqual(labeled.map(\.speaker), ["Speaker 1", "Speaker 2", "Speaker 1"])
        XCTAssertEqual(labeled.map(\.text), segments.map(\.text))
    }

    func testSpeakersAreNumberedByFirstAppearanceNotByID() {
        let labeled = SpeakerLabeler.relabel(
            [others(0, 1000), others(1000, 2000)],
            spans: [span("zeta", 0, 1000), span("alpha", 1000, 2000)]
        )
        XCTAssertEqual(labeled.map(\.speaker), ["Speaker 1", "Speaker 2"])
    }

    func testOverlapIsSummedAcrossSpansOfTheSameSpeaker() {
        let spans = [span("a", 0, 400), span("b", 400, 900), span("a", 900, 1500)]
        let labeled = SpeakerLabeler.relabel([others(0, 1500)], spans: spans)
        XCTAssertEqual(labeled[0].speaker, "Speaker 1")
    }

    func testYouSegmentsAndUnmatchedSegmentsAreUnchanged() {
        let you = TranscriptSegment(speaker: "You", startMs: 0, endMs: 1000, text: "mine")
        let labeled = SpeakerLabeler.relabel(
            [you, others(0, 1000), others(50_000, 51_000)],
            spans: [span("a", 0, 1000)]
        )
        XCTAssertEqual(labeled.map(\.speaker), ["You", "Speaker 1", "Others"])
        XCTAssertEqual(SpeakerLabeler.relabel([others(0, 1000)], spans: []).map(\.speaker), ["Others"])
    }

    func testTrackOffsetShiftsTheSpans() {
        let spans = [span("a", 0, 2000), span("b", 2000, 4000)]
        let segment = [others(2500, 3500)]
        XCTAssertEqual(SpeakerLabeler.relabel(segment, spans: spans).map(\.speaker), ["Speaker 2"])
        let shifted = SpeakerLabeler.relabel(segment, spans: spans, offsetMs: 2000)
        XCTAssertEqual(shifted.map(\.speaker), ["Speaker 1"])
    }

    func testTieGoesToTheEarlierSpeaker() {
        let spans = [span("x", 0, 1000), span("y", 1000, 2000)]
        let labeled = SpeakerLabeler.relabel([others(0, 2000)], spans: spans)
        XCTAssertEqual(labeled[0].speaker, "Speaker 1")
    }

    func testSettingIsOffByDefault() {
        let name = "voice-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name) ?? .standard
        XCTAssertFalse(ExperimentalSettings.isDiarizationEnabled(defaults))
        defaults.set(true, forKey: "experimentalDiarization")
        XCTAssertTrue(ExperimentalSettings.isDiarizationEnabled(defaults))
        defaults.removePersistentDomain(forName: name)
    }
}
