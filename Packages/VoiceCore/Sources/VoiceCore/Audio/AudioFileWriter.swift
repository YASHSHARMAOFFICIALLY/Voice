import AVFoundation
import Foundation

/// Anything that accepts captured audio buffers.
public protocol AudioBufferSink: AnyObject, Sendable {
    func append(_ buffer: AVAudioPCMBuffer)
}

public enum AudioFileWriterError: Error {
    case cannotCreateFormat
    case cannotCreateConverter
}

/// Appends audio in any PCM format to a 16 kHz mono 16-bit CAF file.
///
/// CAF is used because a killed process still leaves a readable file. All file work happens on a
/// private serial queue, so `append` is safe to call from audio threads.
public final class AudioFileWriter: AudioBufferSink, @unchecked Sendable {
    public static let sampleRate: Double = 16000

    public let url: URL

    private let queue = DispatchQueue(label: "voice.audio-file-writer")
    private var file: AVAudioFile?
    private let outputFormat: AVAudioFormat
    private var converter: AVAudioConverter?
    private var converterInputRate: Double = 0
    private var frames: Int64 = 0
    private let maxPending: Int
    private let backlog = Locked<(pending: Int, dropped: Int)>((0, 0))

    /// About 20 s of audio at the usual 100 ms per buffer.
    public static let defaultMaxPending = 200

    /// - Parameter maxPending: how many buffers may wait for the disk before new ones are dropped.
    public init(url: URL, maxPending: Int = AudioFileWriter.defaultMaxPending) throws {
        self.url = url
        self.maxPending = maxPending
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: Self.sampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false
        ]
        let file = try AVAudioFile(
            forWriting: url,
            settings: settings,
            commonFormat: .pcmFormatInt16,
            interleaved: true
        )
        self.file = file
        self.outputFormat = file.processingFormat
    }

    /// Frames written so far, at 16 kHz.
    public var framesWritten: Int64 {
        queue.sync { frames }
    }

    public func append(_ buffer: AVAudioPCMBuffer) {
        // Downmix on the caller's thread: it copies the samples, so the caller may reuse its buffer.
        guard let mono = MonoDownmix.monoFloat(from: buffer) else {
            return
        }
        // A stalled disk must not grow memory without bound: past the limit, buffers are dropped.
        let droppedSoFar = backlog.withLock { state -> Int? in
            guard state.pending < maxPending else {
                state.dropped += 1
                return state.dropped
            }
            state.pending += 1
            return nil
        }
        if let droppedSoFar {
            if droppedSoFar == 1 || droppedSoFar.isMultiple(of: 100) {
                Log.audio.error("AudioFileWriter backlog full, \(droppedSoFar) buffers dropped")
            }
            return
        }
        queue.async { [weak self] in
            self?.write(mono, endOfStream: false)
            self?.backlog.withLock { $0.pending -= 1 }
        }
    }

    /// Buffers dropped because the disk could not keep up.
    public var droppedBuffers: Int {
        backlog.withLock { $0.dropped }
    }

    /// Test hooks: hold back and release the file queue to simulate a stalled disk.
    func suspendWrites() {
        queue.suspend()
    }

    func resumeWrites() {
        queue.resume()
    }

    /// Flushes pending audio and closes the file. Further appends are ignored.
    public func close() {
        queue.sync {
            guard file != nil else {
                return
            }
            write(nil, endOfStream: true)
            file = nil
            let dropped = backlog.withLock { $0.dropped }
            if dropped > 0 {
                Log.audio.error("AudioFileWriter closed with \(dropped) dropped buffers")
            }
            converter = nil
        }
    }

    private func write(_ mono: AVAudioPCMBuffer?, endOfStream: Bool) {
        guard let file else {
            return
        }
        do {
            if let mono {
                try prepareConverter(inputRate: mono.format.sampleRate, inputFormat: mono.format)
            }
            guard let converter else {
                return
            }
            let converted = try Self.convert(
                mono, with: converter, to: outputFormat, endOfStream: endOfStream
            )
            guard converted.frameLength > 0 else {
                return
            }
            try file.write(from: converted)
            frames += Int64(converted.frameLength)
        } catch {
            Log.audio.error("AudioFileWriter write failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func prepareConverter(inputRate: Double, inputFormat: AVAudioFormat) throws {
        if converter != nil, converterInputRate == inputRate {
            return
        }
        guard let created = AVAudioConverter(from: inputFormat, to: outputFormat) else {
            throw AudioFileWriterError.cannotCreateConverter
        }
        converter = created
        converterInputRate = inputRate
    }

    private static func convert(
        _ input: AVAudioPCMBuffer?,
        with converter: AVAudioConverter,
        to format: AVAudioFormat,
        endOfStream: Bool
    ) throws -> AVAudioPCMBuffer {
        let inputFrames = Double(input?.frameLength ?? 0)
        let ratio = format.sampleRate / converter.inputFormat.sampleRate
        let capacity = AVAudioFrameCount(inputFrames * ratio) + 4096
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else {
            throw AudioFileWriterError.cannotCreateFormat
        }
        var pending = input
        var conversionError: NSError?
        converter.convert(to: output, error: &conversionError) { _, status in
            if let buffer = pending {
                pending = nil
                status.pointee = .haveData
                return buffer
            }
            status.pointee = endOfStream ? .endOfStream : .noDataNow
            return nil
        }
        if let conversionError {
            throw conversionError
        }
        return output
    }
}

/// Converts any PCM buffer to mono Float32 at the same sample rate by averaging the channels.
public enum MonoDownmix {
    public static func monoFloat(from buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard buffer.frameLength > 0, let float = deinterleavedFloat(from: buffer) else {
            return nil
        }
        guard
            let monoFormat = AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: float.format.sampleRate,
                channels: 1,
                interleaved: false
            ),
            let mono = AVAudioPCMBuffer(pcmFormat: monoFormat, frameCapacity: float.frameLength),
            let source = float.floatChannelData,
            let target = mono.floatChannelData
        else {
            return nil
        }
        let frames = Int(float.frameLength)
        let channels = Int(float.format.channelCount)
        let scale = 1 / Float(channels)
        for frame in 0..<frames {
            var sum: Float = 0
            for channel in 0..<channels {
                sum += source[channel][frame]
            }
            target[0][frame] = sum * scale
        }
        mono.frameLength = float.frameLength
        return mono
    }

    private static func deinterleavedFloat(from buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        let format = buffer.format
        if format.commonFormat == .pcmFormatFloat32, !format.isInterleaved {
            return buffer
        }
        guard
            let floatFormat = AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: format.sampleRate,
                channels: format.channelCount,
                interleaved: false
            ),
            let converter = AVAudioConverter(from: format, to: floatFormat),
            let output = AVAudioPCMBuffer(pcmFormat: floatFormat, frameCapacity: buffer.frameLength)
        else {
            return nil
        }
        do {
            try converter.convert(to: output, from: buffer)
        } catch {
            return nil
        }
        return output
    }
}
