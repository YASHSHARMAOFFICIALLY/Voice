import AVFoundation
import Foundation

/// A source of live audio, such as the microphone or system audio. Fakes implement this in tests.
public protocol AudioCaptureSource: AnyObject, Sendable {
    /// Host-clock time of the first captured sample in nanoseconds, or nil before audio arrives.
    var firstSampleHostTimeNs: UInt64? { get }
    func start(sink: AudioBufferSink) async throws
    func stop() async
}

enum HostTime {
    static func nanoseconds(fromSeconds seconds: Double) -> UInt64 {
        seconds > 0 ? UInt64(seconds * 1_000_000_000) : 0
    }
}
