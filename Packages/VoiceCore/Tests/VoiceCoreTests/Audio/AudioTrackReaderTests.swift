import AVFoundation
import XCTest
@testable import VoiceCore

final class AudioTrackReaderTests: XCTestCase {
    private let reader = AudioTrackReader()

    func testDurationAndRangesOfA16kFile() throws {
        let url = Fixture.silence10s.url
        XCTAssertEqual(try reader.durationMs(of: url), 10_000)
        XCTAssertEqual(try reader.samples(of: url, fromMs: 2000, toMs: 5000).count, 48_000)
        XCTAssertEqual(try reader.samples(of: url, fromMs: 9000, toMs: 60_000).count, 16_000)
        XCTAssertTrue(try reader.samples(of: url, fromMs: 20_000, toMs: 30_000).isEmpty)
    }

    func testRangeMatchesTheSameSamplesOfTheWholeFile() throws {
        let whole = try AudioTestSupport.readSamples(Fixture.hello.url).samples
        let part = try reader.samples(of: Fixture.hello.url, fromMs: 500, toMs: 1000)
        XCTAssertEqual(part.count, 8000)
        XCTAssertEqual(part, Array(whole[8000..<16_000]))
    }

    func testOtherFormatsAreConvertedTo16kMono() throws {
        let url = AudioTestSupport.tempURL("stereo48k.caf")
        let buffer = AudioTestSupport.sine(seconds: 2, sampleRate: 48000, channelGains: [0.5, 0.5])
        var file: AVAudioFile? = try AVAudioFile(forWriting: url, settings: buffer.format.settings)
        try file?.write(from: buffer)
        file = nil
        XCTAssertEqual(try reader.durationMs(of: url), 2000)
        let samples = try reader.samples(of: url, fromMs: 0, toMs: 1000)
        XCTAssertEqual(Double(samples.count), 16_000, accuracy: 200)
        XCTAssertEqual(AudioTestSupport.rms(samples), 0.3535, accuracy: 0.02)
    }
}
