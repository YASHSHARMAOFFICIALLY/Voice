import AVFoundation
import Foundation

/// Computes RMS levels and throttles them to about 20 updates per second.
public struct LevelMeter: Sendable {
    public static let updatesPerSecond: Double = 20

    private var sumOfSquares: Float = 0
    private var count = 0

    public init() {}

    /// Root mean square of the samples. 0 for silence, about 0.707 for a full-scale sine.
    public static func rms(_ samples: UnsafeBufferPointer<Float>) -> Float {
        guard !samples.isEmpty else {
            return 0
        }
        var sum: Float = 0
        for sample in samples {
            sum += sample * sample
        }
        return (sum / Float(samples.count)).squareRoot()
    }

    public static func rms(_ samples: [Float]) -> Float {
        samples.withUnsafeBufferPointer { rms($0) }
    }

    /// Adds samples and returns one level for each completed 50 ms window.
    public mutating func process(_ samples: UnsafeBufferPointer<Float>, sampleRate: Double) -> [Float] {
        let window = max(1, Int(sampleRate / Self.updatesPerSecond))
        var levels: [Float] = []
        for sample in samples {
            sumOfSquares += sample * sample
            count += 1
            if count >= window {
                levels.append((sumOfSquares / Float(count)).squareRoot())
                sumOfSquares = 0
                count = 0
            }
        }
        return levels
    }

    /// Convenience for the first channel of a Float32 buffer. Other formats return no levels.
    public mutating func process(_ buffer: AVAudioPCMBuffer) -> [Float] {
        guard let data = buffer.floatChannelData else {
            return []
        }
        let samples = UnsafeBufferPointer(start: data[0], count: Int(buffer.frameLength))
        return process(samples, sampleRate: buffer.format.sampleRate)
    }
}
