import AVFoundation
import CoreMedia
import Foundation
import ScreenCaptureKit

public enum SystemAudioCaptureError: Error {
    case noDisplay
}

/// Captures system audio with ScreenCaptureKit. Needs the Screen Recording permission.
///
/// Video is required by `SCStream` but kept minimal: 2×2 pixels, one frame per second, and no
/// video output is attached, so frames are never delivered.
public final class SystemAudioCapture: NSObject, AudioCaptureSource, @unchecked Sendable {
    /// Called when the stream stops with an error, for example when the permission is revoked.
    public var onError: (@Sendable (Error) -> Void)?
    /// Called about 20 times per second with the RMS level, on the capture queue.
    public var onLevel: (@Sendable (Float) -> Void)?

    private let lock = NSLock()
    private let queue = DispatchQueue(label: "voice.system-audio-capture")
    private var stream: SCStream?
    private var sink: AudioBufferSink?
    private var meter = LevelMeter()
    private var firstHostTimeNs: UInt64?

    override public init() {
        super.init()
    }

    public var firstSampleHostTimeNs: UInt64? {
        lock.withLock { firstHostTimeNs }
    }

    public static func makeConfiguration() -> SCStreamConfiguration {
        let configuration = SCStreamConfiguration()
        configuration.capturesAudio = true
        configuration.excludesCurrentProcessAudio = true
        configuration.sampleRate = 48000
        configuration.channelCount = 1
        configuration.width = 2
        configuration.height = 2
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: 1)
        configuration.showsCursor = false
        return configuration
    }

    public func start(sink: AudioBufferSink) async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        guard let display = content.displays.first(where: { $0.displayID == CGMainDisplayID() })
            ?? content.displays.first
        else {
            throw SystemAudioCaptureError.noDisplay
        }
        let filter = SCContentFilter(display: display, excludingWindows: [])
        let stream = SCStream(filter: filter, configuration: Self.makeConfiguration(), delegate: self)
        try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
        lock.withLock {
            self.sink = sink
            self.firstHostTimeNs = nil
            self.stream = stream
        }
        try await stream.startCapture()
    }

    public func stop() async {
        let stream = lock.withLock { () -> SCStream? in
            let current = self.stream
            self.stream = nil
            self.sink = nil
            return current
        }
        guard let stream else {
            return
        }
        do {
            try await stream.stopCapture()
        } catch {
            Log.audio.error("System audio stop failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}

extension SystemAudioCapture: SCStreamOutput, SCStreamDelegate {
    public func stream(
        _ stream: SCStream,
        didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
        of type: SCStreamOutputType
    ) {
        guard type == .audio, sampleBuffer.isValid else {
            return
        }
        guard let buffer = SampleBufferConversion.pcmBuffer(from: sampleBuffer) else {
            return
        }
        let (sink, levels) = lock.withLock { () -> (AudioBufferSink?, [Float]) in
            if firstHostTimeNs == nil {
                firstHostTimeNs = SampleBufferConversion.hostTimeNanoseconds(of: sampleBuffer)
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

    public func stream(_ stream: SCStream, didStopWithError error: Error) {
        Log.audio.error("System audio stream stopped: \(error.localizedDescription, privacy: .public)")
        lock.withLock {
            self.stream = nil
            self.sink = nil
        }
        onError?(error)
    }
}
