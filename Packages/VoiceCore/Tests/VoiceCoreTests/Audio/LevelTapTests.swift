import AVFoundation
import XCTest
@testable import VoiceCore

private final class CountingSink: AudioBufferSink, @unchecked Sendable {
    var buffers = 0
    func append(_ buffer: AVAudioPCMBuffer) {
        buffers += 1
    }
}

private final class Clock: @unchecked Sendable {
    var date = Date(timeIntervalSince1970: 1000)
}

final class LevelTapTests: XCTestCase {
    func testForwardsBuffersAndReportsTheLevel() {
        let sink = CountingSink()
        let tap = LevelTap(next: sink)
        XCTAssertEqual(tap.level, 0)
        tap.append(AudioTestSupport.sine(seconds: 0.5, sampleRate: 48000, channelGains: [0.5, 0.5]))
        XCTAssertEqual(sink.buffers, 1)
        XCTAssertEqual(tap.level, 0.3535, accuracy: 0.01)
        tap.append(AudioTestSupport.sine(seconds: 0.5, sampleRate: 48000, channelGains: [0, 0]))
        XCTAssertEqual(tap.level, 0, accuracy: 0.0001)
        XCTAssertEqual(sink.buffers, 2)
    }

    func testAStaleLevelReadsAsZero() {
        let clock = Clock()
        let tap = LevelTap(next: CountingSink()) { clock.date }
        tap.append(AudioTestSupport.sine(seconds: 0.2, sampleRate: 16000, channelGains: [1]))
        XCTAssertGreaterThan(tap.level, 0.5)
        clock.date += 0.4
        XCTAssertGreaterThan(tap.level, 0.5)
        clock.date += 0.2
        XCTAssertEqual(tap.level, 0)
    }

    func testMeterFraction() {
        XCTAssertEqual(RecordingLevels.meterFraction(0), 0)
        XCTAssertEqual(RecordingLevels.meterFraction(1), 1)
        XCTAssertEqual(RecordingLevels.meterFraction(2), 1)
        XCTAssertEqual(RecordingLevels.meterFraction(0.1), 0.6, accuracy: 0.001)
        XCTAssertEqual(RecordingLevels.meterFraction(0.001), 0)
    }
}
