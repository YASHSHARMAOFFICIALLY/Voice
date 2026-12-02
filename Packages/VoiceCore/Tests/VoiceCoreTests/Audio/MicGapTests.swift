import AVFoundation
import XCTest
@testable import VoiceCore

final class MicGapTests: XCTestCase {
    func testGapBecomesSilenceOfTheSameLength() throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2))
        let silence = try XCTUnwrap(MicGap.silence(seconds: 0.5, format: format))
        XCTAssertEqual(silence.frameLength, 24000)
        XCTAssertEqual(silence.format, format)
        let samples = try XCTUnwrap(silence.floatChannelData)
        for channel in 0..<2 {
            let values = UnsafeBufferPointer(start: samples[channel], count: 24000)
            XCTAssertTrue(values.allSatisfy { $0 == 0 })
        }
    }

    func testJitterAndVeryLongGapsAreNotFilled() throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1))
        XCTAssertEqual(MicGap.frames(seconds: 0.005, sampleRate: 48000), 0)
        XCTAssertEqual(MicGap.frames(seconds: -1, sampleRate: 48000), 0)
        XCTAssertEqual(MicGap.frames(seconds: 31, sampleRate: 48000), 0)
        XCTAssertEqual(MicGap.frames(seconds: 1, sampleRate: 44100), 44100)
        XCTAssertNil(MicGap.silence(seconds: 0, format: format))
    }

    func testRestartRetriesFinishWithinOneSecond() {
        XCTAssertLessThan(MicCapture.restartRetryDelay * Double(MicCapture.restartAttempts - 1), 1)
    }
}
