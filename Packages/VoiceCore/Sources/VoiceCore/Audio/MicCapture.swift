import AVFoundation
import Foundation

public enum MicCaptureError: Error {
    case noInputDevice
}

/// Captures the microphone with an `AVAudioEngine` input tap.
public final class MicCapture: AudioCaptureSource, @unchecked Sendable {
    /// Called about 20 times per second with the RMS level, on an audio thread.
    public var onLevel: (@Sendable (Float) -> Void)?

    private let lock = NSLock()
    private var engine = AVAudioEngine()
    private var sink: AudioBufferSink?
    private var meter = LevelMeter()
    private var firstHostTimeNs: UInt64?
    private var configObserver: NSObjectProtocol?
    private var running = false
    /// Host time, in seconds, at which the last delivered buffer ended.
    private var lastBufferEnd: Double?
    /// True from a device change until the first buffer from the new device.
    private var bridgingGap = false
    private let restartQueue = DispatchQueue(label: "voice.mic-restart")

    /// How often, and how many times, a failed restart is retried: 5 tries in under 1 s.
    static let restartRetryDelay: TimeInterval = 0.2
    static let restartAttempts = 5

    public init() {}

    public var firstSampleHostTimeNs: UInt64? {
        lock.withLock { firstHostTimeNs }
    }

    public func start(sink: AudioBufferSink) async throws {
        lock.withLock {
            self.sink = sink
            self.firstHostTimeNs = nil
            self.lastBufferEnd = nil
            self.bridgingGap = false
            self.running = true
        }
        try startEngine()
        observeConfigurationChanges()
    }

    public func stop() async {
        lock.withLock { running = false }
        if let configObserver {
            NotificationCenter.default.removeObserver(configObserver)
        }
        configObserver = nil
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        lock.withLock { sink = nil }
    }

    private func startEngine() throws {
        AudioDevices.applySelection(to: engine)
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw MicCaptureError.noInputDevice
        }
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { [weak self] buffer, time in
            self?.handle(buffer, time: time)
        }
        engine.prepare()
        try engine.start()
    }

    private func handle(_ buffer: AVAudioPCMBuffer, time: AVAudioTime) {
        var gap: Double = 0
        let (sink, levels) = lock.withLock { () -> (AudioBufferSink?, [Float]) in
            if time.isHostTimeValid {
                let seconds = AVAudioTime.seconds(forHostTime: time.hostTime)
                if firstHostTimeNs == nil {
                    firstHostTimeNs = HostTime.nanoseconds(fromSeconds: seconds)
                }
                if bridgingGap, let lastBufferEnd {
                    gap = seconds - lastBufferEnd
                }
                bridgingGap = false
                lastBufferEnd = seconds + Double(buffer.frameLength) / buffer.format.sampleRate
            }
            return (self.sink, meter.process(buffer))
        }
        // Audio lost while switching devices is replaced by silence of the same length, so the
        // mic track stays in step with the system track.
        if let silence = MicGap.silence(seconds: gap, format: buffer.format) {
            Log.audio.notice("Bridged a \(Int(gap * 1000)) ms gap after the input device change")
            sink?.append(silence)
        }
        sink?.append(buffer)
        guard let onLevel else {
            return
        }
        for level in levels {
            onLevel(level)
        }
    }

    /// The input device changed (AirPods connected, USB mic unplugged). Restart on the new device
    /// and keep feeding the same sink, so the recording continues in the same file.
    private func observeConfigurationChanges() {
        configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: engine,
            queue: nil
        ) { [weak self] _ in
            self?.restartAfterConfigurationChange()
        }
    }

    private func restartAfterConfigurationChange() {
        restartQueue.async { [weak self] in
            self?.restart(attempt: 1)
        }
    }

    /// A new device can take a moment to report a usable format, so a failed restart is retried.
    private func restart(attempt: Int) {
        guard lock.withLock({ running }) else {
            return
        }
        lock.withLock { bridgingGap = true }
        engine.stop()
        do {
            try startEngine()
            let format = engine.inputNode.outputFormat(forBus: 0)
            Log.audio.notice(
                "Input device changed; microphone capture restarted at \(Int(format.sampleRate)) Hz"
            )
        } catch {
            Log.audio.error("Mic restart \(attempt) failed: \(error.localizedDescription, privacy: .public)")
            guard attempt < Self.restartAttempts else {
                return
            }
            restartQueue.asyncAfter(deadline: .now() + Self.restartRetryDelay) { [weak self] in
                self?.restart(attempt: attempt + 1)
            }
        }
    }
}

/// The silence that stands in for audio lost during an input device change.
public enum MicGap {
    /// Gaps shorter than this are normal scheduling jitter and are left alone.
    public static let minimumSeconds: Double = 0.02
    /// A longer gap means the Mac slept or had no input device; it is not filled.
    public static let maximumSeconds: Double = 30

    public static func frames(seconds: Double, sampleRate: Double) -> Int {
        guard seconds >= minimumSeconds, seconds <= maximumSeconds, sampleRate > 0 else {
            return 0
        }
        return Int((seconds * sampleRate).rounded())
    }

    public static func silence(seconds: Double, format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let count = frames(seconds: seconds, sampleRate: format.sampleRate)
        guard count > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count))
        else {
            return nil
        }
        // A new PCM buffer's memory is already zeroed.
        buffer.frameLength = AVAudioFrameCount(count)
        return buffer
    }
}
