import AVFoundation
import XCTest
@testable import VoiceCore

final class AudioFileWriterTests: XCTestCase {
    func testConverts48kStereoFloatTo16kMonoInt16() throws {
        let url = AudioTestSupport.tempURL("out.caf")
        let writer = try AudioFileWriter(url: url)
        // Feed 1 s in ten 100 ms buffers, like a real tap.
        for _ in 0..<10 {
            writer.append(AudioTestSupport.sine(seconds: 0.1, sampleRate: 48000, channelGains: [0.5, 0.5]))
        }
        writer.close()

        let (samples, format) = try AudioTestSupport.readSamples(url)
        XCTAssertEqual(format.sampleRate, 16000)
        XCTAssertEqual(format.channelCount, 1)
        XCTAssertEqual(format.settings[AVLinearPCMBitDepthKey] as? Int, 16)
        XCTAssertEqual(format.settings[AVLinearPCMIsFloatKey] as? Bool, false)
        XCTAssertEqual(Double(samples.count), 16000, accuracy: 160)
        XCTAssertEqual(Double(writer.framesWritten), Double(samples.count))
        XCTAssertEqual(AudioTestSupport.rms(samples), 0.5 * 0.7071, accuracy: 0.03)
    }

    func testMonoDownmixAveragesChannels() throws {
        let stereo = AudioTestSupport.sine(seconds: 0.1, sampleRate: 16000, channelGains: [1.0, 0.0])
        let mono = try XCTUnwrap(MonoDownmix.monoFloat(from: stereo))
        XCTAssertEqual(mono.format.channelCount, 1)
        XCTAssertEqual(mono.frameLength, stereo.frameLength)
        let left = stereo.floatChannelData![0]
        let out = mono.floatChannelData![0]
        for frame in stride(from: 0, to: Int(mono.frameLength), by: 37) {
            XCTAssertEqual(out[frame], left[frame] / 2, accuracy: 1e-6)
        }
    }

    func testOppositePhaseChannelsCancel() throws {
        let url = AudioTestSupport.tempURL("cancel.caf")
        let writer = try AudioFileWriter(url: url)
        writer.append(AudioTestSupport.sine(seconds: 0.5, sampleRate: 16000, channelGains: [0.5, -0.5]))
        writer.close()
        let (samples, _) = try AudioTestSupport.readSamples(url)
        XCTAssertLessThan(AudioTestSupport.rms(samples), 0.001)
    }

    func testAcceptsInterleavedInt16Input() throws {
        let format = AVAudioFormat(
            commonFormat: .pcmFormatInt16, sampleRate: 44100, channels: 2, interleaved: true
        )!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44100)!
        buffer.frameLength = 44100
        let data = buffer.int16ChannelData![0]
        for frame in 0..<44100 {
            let value = Int16(12000 * sin(2 * Double.pi * 440 * Double(frame) / 44100))
            data[frame * 2] = value
            data[frame * 2 + 1] = value
        }
        let url = AudioTestSupport.tempURL("int16.caf")
        let writer = try AudioFileWriter(url: url)
        writer.append(buffer)
        writer.close()
        let (samples, _) = try AudioTestSupport.readSamples(url)
        XCTAssertEqual(Double(samples.count), 16000, accuracy: 160)
        XCTAssertGreaterThan(AudioTestSupport.rms(samples), 0.2)
    }

    func testAppendAfterCloseIsIgnored() throws {
        let url = AudioTestSupport.tempURL("closed.caf")
        let writer = try AudioFileWriter(url: url)
        writer.append(AudioTestSupport.sine(seconds: 0.2, sampleRate: 16000, channelGains: [0.5]))
        writer.close()
        let frames = writer.framesWritten
        writer.append(AudioTestSupport.sine(seconds: 0.2, sampleRate: 16000, channelGains: [0.5]))
        writer.close()
        XCTAssertEqual(writer.framesWritten, frames)
        XCTAssertEqual(Double(frames), 3200, accuracy: 32)
    }

    func testAStalledDiskDropsBuffersInsteadOfQueueingWithoutBound() throws {
        let url = AudioTestSupport.tempURL("bounded.caf")
        let writer = try AudioFileWriter(url: url, maxPending: 5)
        writer.suspendWrites()
        for _ in 0..<12 {
            writer.append(AudioTestSupport.sine(seconds: 0.1, sampleRate: 16000, channelGains: [0.5]))
        }
        XCTAssertEqual(writer.droppedBuffers, 7)
        writer.resumeWrites()
        // Once the disk catches up there is room again.
        _ = writer.framesWritten
        writer.append(AudioTestSupport.sine(seconds: 0.1, sampleRate: 16000, channelGains: [0.5]))
        writer.close()
        XCTAssertEqual(writer.droppedBuffers, 7)

        let (samples, _) = try AudioTestSupport.readSamples(url)
        XCTAssertEqual(Double(samples.count), 6 * 1600, accuracy: 160)
    }

    func testNothingIsDroppedWhenTheDiskKeepsUp() throws {
        let writer = try AudioFileWriter(url: AudioTestSupport.tempURL("steady.caf"), maxPending: 5)
        for _ in 0..<50 {
            writer.append(AudioTestSupport.sine(seconds: 0.1, sampleRate: 16000, channelGains: [0.5]))
            _ = writer.framesWritten
        }
        writer.close()
        XCTAssertEqual(writer.droppedBuffers, 0)
    }
}
