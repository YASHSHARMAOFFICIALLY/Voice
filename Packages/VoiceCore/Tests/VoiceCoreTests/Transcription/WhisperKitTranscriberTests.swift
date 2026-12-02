import WhisperKit
import XCTest
@testable import VoiceCore

final class WhisperKitTranscriberTests: XCTestCase {
    func testDecodingOptionsUseVADChunkingAndTemperatureFallback() {
        let auto = WhisperKitTranscriber.decodingOptions(for: TranscriptionOptions(), promptTokens: nil)
        XCTAssertEqual(auto.chunkingStrategy, .vad)
        XCTAssertEqual(auto.temperature, 0)
        XCTAssertGreaterThan(auto.temperatureFallbackCount, 0)
        XCTAssertNil(auto.language)
        XCTAssertTrue(auto.detectLanguage)
        XCTAssertNil(auto.promptTokens)
        XCTAssertTrue(auto.skipSpecialTokens)

        let forced = WhisperKitTranscriber.decodingOptions(
            for: TranscriptionOptions(language: "hi"),
            promptTokens: [1, 2]
        )
        XCTAssertEqual(forced.language, "hi")
        XCTAssertFalse(forced.detectLanguage)
        XCTAssertEqual(forced.promptTokens, [1, 2])
    }

    func testEmptyVocabularyGivesNoPromptTokens() {
        XCTAssertNil(WhisperKitTranscriber.promptTokens(for: [], tokenizer: nil))
        XCTAssertNil(WhisperKitTranscriber.promptTokens(for: ["  "], tokenizer: nil))
    }

    func testRawSegmentsConvertSecondsToMillisecondsAndSort() {
        let segments = [
            TranscriptionSegment(start: 2.5, end: 4.0, text: " second ", avgLogprob: -0.4, noSpeechProb: 0.1),
            TranscriptionSegment(start: 0.0, end: 1.234, text: "first", avgLogprob: -0.2, noSpeechProb: 0.0)
        ]
        let raw = WhisperKitTranscriber.rawSegments(from: segments)
        XCTAssertEqual(raw.map(\.text), ["first", "second"])
        XCTAssertEqual(raw[0].endMs, 1234)
        XCTAssertEqual(raw[1].startMs, 2500)
        XCTAssertEqual(raw[1].avgLogprob, -0.4, accuracy: 0.0001)
        XCTAssertEqual(raw[1].noSpeechProb, 0.1, accuracy: 0.0001)
    }

    func testMissingModelThrows() async {
        let missing = URL(fileURLWithPath: "/tmp/voice-no-such-model-\(UUID().uuidString)")
        let transcriber = WhisperKitTranscriber(modelFolder: missing, tokenizerFolder: missing)
        do {
            _ = try await transcriber.transcribe(samples: [0, 0, 0], options: TranscriptionOptions())
            XCTFail("should throw")
        } catch {
            XCTAssertEqual(
                error as? WhisperKitTranscriberError,
                .modelNotDownloaded(missing.lastPathComponent)
            )
        }
    }
}
