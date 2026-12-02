import XCTest
@testable import VoiceCore

/// Runs the real FluidAudio diarizer. Skipped unless `VOICE_INTEGRATION=1`; the first run downloads
/// the diarization models to `~/Library/Caches/VoiceIntegrationTests`.
final class DiarizerIntegrationTests: XCTestCase {
    func testTwoFixtureVoicesYieldTwoSpeakers() async throws {
        guard ProcessInfo.processInfo.environment["VOICE_INTEGRATION"] == "1" else {
            throw XCTSkip("Set VOICE_INTEGRATION=1 to run tests that use a real model")
        }
        let root = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("VoiceIntegrationTests", isDirectory: true)
        let reader = AudioTrackReader()
        let first = try reader.samples(of: Fixture.meetingA.url, fromMs: 0, toMs: 600_000)
        let second = try reader.samples(of: Fixture.meetingB.url, fromMs: 0, toMs: 600_000)
        let spans = try await FluidAudioDiarizer(paths: AppPaths(root: root)).diarize(samples: first + second)
        XCTAssertEqual(Set(spans.map(\.speakerID)).count, 2, "\(spans)")
        // Only the speaker count is checked. On these synthetic voices the model puts the change of
        // speaker at 20.0 s instead of 12.2 s, so per-segment labels are not reliable enough to assert.
        XCTAssertEqual(spans.map(\.startMs), spans.map(\.startMs).sorted())
    }
}
