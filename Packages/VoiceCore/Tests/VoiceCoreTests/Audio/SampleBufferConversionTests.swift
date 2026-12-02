import AVFoundation
import CoreMedia
import XCTest
@testable import VoiceCore

final class SampleBufferConversionTests: XCTestCase {
    private func makeSampleBuffer(from buffer: AVAudioPCMBuffer, seconds: Double) throws -> CMSampleBuffer {
        var sampleBuffer: CMSampleBuffer?
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: CMTimeScale(buffer.format.sampleRate)),
            presentationTimeStamp: CMTime(seconds: seconds, preferredTimescale: 1_000_000_000),
            decodeTimeStamp: .invalid
        )
        let created = CMSampleBufferCreate(
            allocator: kCFAllocatorDefault,
            dataBuffer: nil,
            dataReady: false,
            makeDataReadyCallback: nil,
            refcon: nil,
            formatDescription: buffer.format.formatDescription,
            sampleCount: CMItemCount(buffer.frameLength),
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleSizeEntryCount: 0,
            sampleSizeArray: nil,
            sampleBufferOut: &sampleBuffer
        )
        XCTAssertEqual(created, noErr)
        let unwrapped = try XCTUnwrap(sampleBuffer)
        let filled = CMSampleBufferSetDataBufferFromAudioBufferList(
            unwrapped,
            blockBufferAllocator: kCFAllocatorDefault,
            blockBufferMemoryAllocator: kCFAllocatorDefault,
            flags: 0,
            bufferList: buffer.audioBufferList
        )
        XCTAssertEqual(filled, noErr)
        return unwrapped
    }

    func testConvertsSampleBufferToPCMBufferWithSameFrames() throws {
        let source = AudioTestSupport.sine(seconds: 0.1, sampleRate: 48000, channelGains: [0.5])
        let sampleBuffer = try makeSampleBuffer(from: source, seconds: 12.5)
        let converted = try XCTUnwrap(SampleBufferConversion.pcmBuffer(from: sampleBuffer))
        XCTAssertEqual(converted.frameLength, source.frameLength)
        XCTAssertEqual(converted.format.sampleRate, 48000)
        XCTAssertEqual(converted.format.channelCount, 1)
        let expected = source.floatChannelData![0]
        let actual = converted.floatChannelData![0]
        for frame in stride(from: 0, to: Int(source.frameLength), by: 97) {
            XCTAssertEqual(actual[frame], expected[frame], accuracy: 1e-6)
        }
    }

    func testStereoSampleBufferKeepsBothChannels() throws {
        let source = AudioTestSupport.sine(seconds: 0.05, sampleRate: 48000, channelGains: [0.5, 0.25])
        let sampleBuffer = try makeSampleBuffer(from: source, seconds: 1)
        let converted = try XCTUnwrap(SampleBufferConversion.pcmBuffer(from: sampleBuffer))
        XCTAssertEqual(converted.frameLength, source.frameLength)
        XCTAssertEqual(converted.format.channelCount, 2)
        XCTAssertEqual(converted.floatChannelData![1][100], source.floatChannelData![1][100], accuracy: 1e-6)
    }

    func testHostTimeComesFromPresentationTimestamp() throws {
        let source = AudioTestSupport.sine(seconds: 0.01, sampleRate: 48000, channelGains: [0.5])
        let sampleBuffer = try makeSampleBuffer(from: source, seconds: 12.5)
        XCTAssertEqual(SampleBufferConversion.hostTimeNanoseconds(of: sampleBuffer), 12_500_000_000)
    }

    func testStreamConfigurationIsAudioFirstWithMinimalVideo() {
        let configuration = SystemAudioCapture.makeConfiguration()
        XCTAssertTrue(configuration.capturesAudio)
        XCTAssertTrue(configuration.excludesCurrentProcessAudio)
        XCTAssertEqual(configuration.sampleRate, 48000)
        XCTAssertEqual(configuration.channelCount, 1)
        XCTAssertEqual(configuration.width, 2)
        XCTAssertEqual(configuration.height, 2)
        XCTAssertEqual(configuration.minimumFrameInterval.seconds, 1)
    }
}
