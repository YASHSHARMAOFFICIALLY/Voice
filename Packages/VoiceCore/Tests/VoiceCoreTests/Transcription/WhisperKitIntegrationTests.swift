import XCTest
@testable import VoiceCore

/// Runs a real Whisper model. Skipped unless `VOICE_INTEGRATION=1` (`./scripts/test.sh --integration`),
/// because it downloads `openai_whisper-tiny` (about 77 MB) on first use.
final class WhisperKitIntegrationTests: XCTestCase {
    private static let cachePaths = AppPaths(
        root: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("VoiceIntegrationTests", isDirectory: true)
    )
    private static var shared: WhisperKitTranscriber?

    private func transcriber() async throws -> WhisperKitTranscriber {
        guard ProcessInfo.processInfo.environment["VOICE_INTEGRATION"] == "1" else {
            throw XCTSkip("Set VOICE_INTEGRATION=1 to run tests that use a real model")
        }
        if let shared = Self.shared {
            return shared
        }
        let models = ModelManager(paths: Self.cachePaths)
        if !models.isDownloaded(.tiny) {
            try await models.download(.tiny)
        }
        let transcriber = WhisperKitTranscriber(models: models, variant: .tiny, paths: Self.cachePaths)
        Self.shared = transcriber
        return transcriber
    }

    private func text(_ segments: [RawSegment]) -> String {
        segments.map(\.text).joined(separator: " ").lowercased()
    }

    func testHelloFixture() async throws {
        let transcriber = try await transcriber()
        let segments = try await transcriber.transcribe(
            fileURL: Fixture.hello.url,
            options: TranscriptionOptions(language: "en")
        )
        let transcript = text(HallucinationFilter().filter(segments))
        XCTAssertTrue(transcript.contains("hello"), transcript)
        XCTAssertTrue(transcript.contains("test"), transcript)
    }

    func testMeetingFixtureHasTimedSegments() async throws {
        let transcriber = try await transcriber()
        let segments = try await transcriber.transcribe(
            fileURL: Fixture.meetingA.url,
            options: TranscriptionOptions()
        )
        let kept = HallucinationFilter().filter(segments)
        XCTAssertFalse(kept.isEmpty)
        XCTAssertGreaterThan(text(kept).split(separator: " ").count, 10)
        let durationMs = try AudioTrackReader().durationMs(of: Fixture.meetingA.url)
        for segment in kept {
            XCTAssertLessThan(segment.startMs, segment.endMs)
            XCTAssertLessThanOrEqual(segment.endMs, durationMs + 1000)
        }
        XCTAssertEqual(kept.map(\.startMs), kept.map(\.startMs).sorted())
    }

    func testSilenceYieldsNoSegmentsAfterTheFilter() async throws {
        let transcriber = try await transcriber()
        let segments = try await transcriber.transcribe(
            fileURL: Fixture.silence10s.url,
            options: TranscriptionOptions(language: "en")
        )
        XCTAssertEqual(HallucinationFilter().filter(segments).map(\.text), [])
    }

    func testSamplesAndFileGiveTheSameText() async throws {
        let transcriber = try await transcriber()
        let options = TranscriptionOptions(language: "en")
        let samples = try AudioTrackReader().samples(of: Fixture.hello.url, fromMs: 0, toMs: 60_000)
        let fromSamples = try await transcriber.transcribe(samples: samples, options: options)
        let fromFile = try await transcriber.transcribe(fileURL: Fixture.hello.url, options: options)
        XCTAssertEqual(text(fromSamples), text(fromFile))
    }
}
