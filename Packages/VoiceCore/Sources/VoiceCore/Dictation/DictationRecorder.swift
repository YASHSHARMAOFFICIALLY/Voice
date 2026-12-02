import AVFoundation
import Foundation

public enum DictationRecorderError: Error, Equatable {
    case noInput
    case converterUnavailable
}

/// Captures the microphone into memory as 16 kHz mono floats, ready for Whisper.
///
/// It uses its own `AVAudioEngine`, so it works while a meeting recording runs on the same input.
/// `prepare()` at launch allocates the engine's resources without opening the microphone, which
/// keeps `start()` under 100 ms. Nothing is written to disk.
public final class DictationRecorder: @unchecked Sendable {
    public static let sampleRate: Double = 16_000

    /// Called on the audio thread with the level (0…1) of each captured buffer.
    public var onLevel: (@Sendable (Float) -> Void)?

    private let engine = AVAudioEngine()
    private let lock = NSLock()
    private var samples: [Float] = []
    private var converter: AVAudioConverter?
    private var isRunning = false
    private let outputFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32,
        sampleRate: DictationRecorder.sampleRate,
        channels: 1,
        interleaved: false
    )

    public init() {}

    /// Allocates audio resources ahead of the first recording. Does not open the microphone.
    public func prepare() {
        _ = engine.inputNode
        engine.prepare()
    }

    public func start() throws {
        guard !isRunning else {
            return
        }
        AudioDevices.applySelection(to: engine)
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw DictationRecorderError.noInput
        }
        guard let outputFormat, let converter = AVAudioConverter(from: format, to: outputFormat) else {
            throw DictationRecorderError.converterUnavailable
        }
        lock.withLock {
            samples.removeAll(keepingCapacity: true)
            self.converter = converter
        }
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            self?.append(buffer)
        }
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw error
        }
        isRunning = true
    }

    /// Stops and returns everything captured since `start()`.
    @discardableResult
    public func stop() -> [Float] {
        guard isRunning else {
            return []
        }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        isRunning = false
        // Ready for the next key press.
        engine.prepare()
        return lock.withLock {
            let captured = samples
            samples.removeAll(keepingCapacity: true)
            converter = nil
            return captured
        }
    }

    private func append(_ buffer: AVAudioPCMBuffer) {
        guard let outputFormat, let converter = lock.withLock({ self.converter }) else {
            return
        }
        let converted = Self.convert(buffer, with: converter, to: outputFormat)
        guard !converted.isEmpty else {
            return
        }
        onLevel?(LevelMeter.rms(converted))
        lock.withLock {
            samples.append(contentsOf: converted)
        }
    }

    /// Converts one buffer to 16 kHz mono. Internal so tests can run it without a microphone.
    static func convert(
        _ buffer: AVAudioPCMBuffer,
        with converter: AVAudioConverter,
        to format: AVAudioFormat
    ) -> [Float] {
        let ratio = format.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 32
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else {
            return []
        }
        var consumed = false
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in
            if consumed {
                status.pointee = .noDataNow
                return nil
            }
            consumed = true
            status.pointee = .haveData
            return buffer
        }
        guard error == nil, let channel = output.floatChannelData?[0] else {
            return []
        }
        return Array(UnsafeBufferPointer(start: channel, count: Int(output.frameLength)))
    }
}
