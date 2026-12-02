import AVFoundation
import Foundation

/// Passes buffers on to another sink and keeps the most recent RMS level for a level meter.
public final class LevelTap: AudioBufferSink, @unchecked Sendable {
    private let next: AudioBufferSink
    private let lock = NSLock()
    private var meter = LevelMeter()
    private var latest: Float = 0
    private var updatedAt: Date?
    private let now: @Sendable () -> Date

    /// A level older than this reads as 0, so a stalled source shows a flat meter.
    public static let staleAfter: TimeInterval = 0.5

    public init(next: AudioBufferSink, now: @escaping @Sendable () -> Date = { Date() }) {
        self.next = next
        self.now = now
    }

    /// RMS of the latest 50 ms window, 0 to about 1. 0 when no audio arrived recently.
    public var level: Float {
        lock.lock()
        defer { lock.unlock() }
        guard let updatedAt, now().timeIntervalSince(updatedAt) <= Self.staleAfter else {
            return 0
        }
        return latest
    }

    public func append(_ buffer: AVAudioPCMBuffer) {
        if let mono = MonoDownmix.monoFloat(from: buffer) {
            lock.lock()
            if let last = meter.process(mono).last {
                latest = last
                updatedAt = now()
            }
            lock.unlock()
        }
        next.append(buffer)
    }
}

/// The current input level of each track of a recording.
public struct RecordingLevels: Equatable, Sendable {
    public var mic: Float
    public var system: Float

    public init(mic: Float = 0, system: Float = 0) {
        self.mic = mic
        self.system = system
    }

    /// Maps an RMS level to 0...1 on a decibel scale from -50 dB to 0 dB, which is how loud it looks.
    public static func meterFraction(_ rms: Float) -> Double {
        guard rms > 0 else {
            return 0
        }
        let decibels = 20 * log10(Double(rms))
        return min(1, max(0, (decibels + 50) / 50))
    }
}
