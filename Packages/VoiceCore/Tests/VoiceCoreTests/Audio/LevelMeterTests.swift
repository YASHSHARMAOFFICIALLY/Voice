import XCTest
@testable import VoiceCore

final class LevelMeterTests: XCTestCase {
    private func sine(amplitude: Float, count: Int, sampleRate: Double = 16000) -> [Float] {
        (0..<count).map { amplitude * Float(sin(2 * Double.pi * 440 * Double($0) / sampleRate)) }
    }

    func testSilenceIsZero() {
        XCTAssertEqual(LevelMeter.rms([Float](repeating: 0, count: 1600)), 0, accuracy: 1e-6)
        XCTAssertEqual(LevelMeter.rms([]), 0)
    }

    func testFullScaleSineIsAboutPoint707() {
        XCTAssertEqual(LevelMeter.rms(sine(amplitude: 1, count: 16000)), 0.707, accuracy: 0.01)
    }

    func testThrottlesToTwentyUpdatesPerSecond() {
        var meter = LevelMeter()
        let samples = sine(amplitude: 1, count: 16000)
        var levels: [Float] = []
        // Feed in uneven buffers, as a tap would.
        for chunk in stride(from: 0, to: samples.count, by: 1000) {
            let slice = Array(samples[chunk..<min(chunk + 1000, samples.count)])
            slice.withUnsafeBufferPointer { levels += meter.process($0, sampleRate: 16000) }
        }
        XCTAssertEqual(levels.count, 20)
        for level in levels {
            XCTAssertEqual(level, 0.707, accuracy: 0.02)
        }
    }

    func testPartialWindowEmitsNothing() {
        var meter = LevelMeter()
        let samples = [Float](repeating: 0.5, count: 799)
        let levels = samples.withUnsafeBufferPointer { meter.process($0, sampleRate: 16000) }
        XCTAssertTrue(levels.isEmpty)
    }
}
