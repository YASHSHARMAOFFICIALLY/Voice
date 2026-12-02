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

    public init() {}

    public var firstSampleHostTimeNs: UInt64? {
        lock.withLock { firstHostTimeNs }
    }

    public func start(sink: AudioBufferSink) async throws {
        lock.withLock {
            self.sink = sink
            self.firstHostTimeNs = nil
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
        let (sink, levels) = lock.withLock { () -> (AudioBufferSink?, [Float]) in
            if firstHostTimeNs == nil, time.isHostTimeValid {
                let seconds = AVAudioTime.seconds(forHostTime: time.hostTime)
                firstHostTimeNs = HostTime.nanoseconds(fromSeconds: seconds)
            }
            return (self.sink, meter.process(buffer))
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
        guard lock.withLock({ running }) else {
            return
        }
        Log.audio.notice("Input device configuration changed; restarting microphone capture")
        engine.stop()
        do {
            try startEngine()
        } catch {
            Log.audio.error("Mic restart failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}
