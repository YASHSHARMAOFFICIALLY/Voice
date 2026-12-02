import AVFoundation
import Foundation

/// Reads parts of a recorded track as 16 kHz mono samples.
public protocol AudioTrackReading: Sendable {
    func durationMs(of url: URL) throws -> Int
    /// Samples from `fromMs` up to `toMs`, at 16 kHz mono.
    func samples(of url: URL, fromMs: Int, toMs: Int) throws -> [Float]
}

public enum AudioTrackReaderError: Error {
    case cannotAllocateBuffer
    case cannotConvert
}

public struct AudioTrackReader: AudioTrackReading {
    public static let sampleRate: Double = 16000

    public init() {}

    public func durationMs(of url: URL) throws -> Int {
        let file = try AVAudioFile(forReading: url)
        return Int((Double(file.length) / file.fileFormat.sampleRate * 1000).rounded(.down))
    }

    public func samples(of url: URL, fromMs: Int, toMs: Int) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        let rate = file.processingFormat.sampleRate
        let start = min(AVAudioFramePosition(Double(fromMs) / 1000 * rate), file.length)
        let end = min(AVAudioFramePosition(Double(toMs) / 1000 * rate), file.length)
        guard end > start else {
            return []
        }
        let count = AVAudioFrameCount(end - start)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: count) else {
            throw AudioTrackReaderError.cannotAllocateBuffer
        }
        file.framePosition = start
        try file.read(into: buffer, frameCount: count)
        guard let mono = MonoDownmix.monoFloat(from: buffer) else {
            return []
        }
        let output = rate == Self.sampleRate ? mono : try Self.resample(mono)
        guard let data = output.floatChannelData else {
            return []
        }
        return Array(UnsafeBufferPointer(start: data[0], count: Int(output.frameLength)))
    }

    private static func resample(_ input: AVAudioPCMBuffer) throws -> AVAudioPCMBuffer {
        let ratio = sampleRate / input.format.sampleRate
        let capacity = AVAudioFrameCount(Double(input.frameLength) * ratio) + 4096
        guard
            let format = AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: sampleRate,
                channels: 1,
                interleaved: false
            ),
            let converter = AVAudioConverter(from: input.format, to: format),
            let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity)
        else {
            throw AudioTrackReaderError.cannotConvert
        }
        var pending: AVAudioPCMBuffer? = input
        var conversionError: NSError?
        converter.convert(to: output, error: &conversionError) { _, status in
            if let buffer = pending {
                pending = nil
                status.pointee = .haveData
                return buffer
            }
            status.pointee = .endOfStream
            return nil
        }
        if let conversionError {
            throw conversionError
        }
        return output
    }
}
