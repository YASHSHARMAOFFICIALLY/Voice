import AVFoundation
import XCTest

enum AudioTestSupport {
    static func tempURL(_ name: String) -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("voice-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent(name)
    }

    /// A sine wave. `channelGains` sets the amplitude per channel.
    static func sine(
        seconds: Double,
        sampleRate: Double,
        channelGains: [Float],
        frequency: Double = 440
    ) -> AVAudioPCMBuffer {
        let format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: sampleRate,
            channels: AVAudioChannelCount(channelGains.count),
            interleaved: false
        )!
        let frames = AVAudioFrameCount(seconds * sampleRate)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        for (channel, gain) in channelGains.enumerated() {
            let data = buffer.floatChannelData![channel]
            for frame in 0..<Int(frames) {
                data[frame] = gain * Float(sin(2 * Double.pi * frequency * Double(frame) / sampleRate))
            }
        }
        return buffer
    }

    /// Reads a whole audio file as Float32 samples of its first channel.
    static func readSamples(_ url: URL) throws -> (samples: [Float], format: AVAudioFormat) {
        let file = try AVAudioFile(forReading: url)
        let capacity = AVAudioFrameCount(file.length)
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: capacity)!
        try file.read(into: buffer)
        let data = buffer.floatChannelData![0]
        let samples = Array(UnsafeBufferPointer(start: data, count: Int(buffer.frameLength)))
        return (samples, file.fileFormat)
    }

    static func rms(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else {
            return 0
        }
        let sum = samples.reduce(Float(0)) { $0 + $1 * $1 }
        return (sum / Float(samples.count)).squareRoot()
    }
}
