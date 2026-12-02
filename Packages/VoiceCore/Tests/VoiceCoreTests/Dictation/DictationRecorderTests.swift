import AVFoundation
import XCTest
@testable import VoiceCore

final class DictationRecorderTests: XCTestCase {
    /// One second of a 440 Hz tone at 48 kHz stereo becomes about one second at 16 kHz mono.
    func testConversionTo16kMono() throws {
        let input = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        let output = try XCTUnwrap(AVAudioFormat(
            commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false
        ))
        let converter = try XCTUnwrap(AVAudioConverter(from: input, to: output))
        var total: [Float] = []
        for chunk in 0..<10 {
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: input, frameCapacity: 4800))
            buffer.frameLength = 4800
            for channel in 0..<2 {
                let data = try XCTUnwrap(buffer.floatChannelData?[channel])
                for frame in 0..<4800 {
                    let time = Double(chunk * 4800 + frame) / 48_000
                    data[frame] = Float(sin(2 * .pi * 440 * time)) * 0.5
                }
            }
            total += DictationRecorder.convert(buffer, with: converter, to: output)
        }
        XCTAssertEqual(Double(total.count), 16_000, accuracy: 400)
        XCTAssertEqual(LevelMeter.rms(total), 0.5 / Float(2).squareRoot(), accuracy: 0.05)
    }

    func testStopWithoutStartReturnsNothing() {
        XCTAssertTrue(DictationRecorder().stop().isEmpty)
    }
}
