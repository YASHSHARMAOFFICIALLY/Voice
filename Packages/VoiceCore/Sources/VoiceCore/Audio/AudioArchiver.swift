import AVFoundation
import Foundation

public enum AudioArchiverError: Error, Equatable {
    case durationMismatch(sourceSeconds: Double, archivedSeconds: Double)
    case cannotAllocateBuffer
}

/// Shrinks a finished meeting's recordings from CAF to AAC (`.m4a`, 48 kbps mono).
///
/// The CAF is deleted only after the m4a has been read back and its duration matches, and after
/// the meeting row points at the m4a. If anything fails, the CAF stays and the row is unchanged.
public struct AudioArchiver: Sendable {
    public static let bitRate = 48_000
    public static let maxDurationDifference = 0.5

    private let paths: AppPaths
    private let meetings: MeetingStore

    public init(paths: AppPaths, meetings: MeetingStore) {
        self.paths = paths
        self.meetings = meetings
    }

    /// Archives both tracks of a meeting. Returns the tracks that were converted. A track that fails
    /// is logged and left as it was.
    @discardableResult
    public func archive(meetingID: String) throws -> [AudioTrack] {
        guard let meeting = try meetings.fetch(meetingID) else {
            throw MeetingStoreError.notFound(meetingID)
        }
        var archived: [AudioTrack] = []
        for track in AudioTrack.allCases {
            let isMic = track == .mic
            guard let relativePath = isMic ? meeting.micPath : meeting.systemPath else {
                continue
            }
            let source = paths.absolute(relativePath)
            guard source.pathExtension.lowercased() == "caf" else {
                continue
            }
            do {
                let destination = try Self.convert(source)
                let newPath = paths.relative(destination)
                try meetings.update(meetingID) { meeting in
                    if isMic {
                        meeting.micPath = newPath
                    } else {
                        meeting.systemPath = newPath
                    }
                }
                try FileManager.default.removeItem(at: source)
                archived.append(track)
            } catch {
                let reason = error.localizedDescription
                Log.audio.error("Archiving failed, keeping CAF: \(reason, privacy: .public)")
            }
        }
        return archived
    }

    /// Writes `<name>.m4a` next to `source` and verifies it. Does not delete `source`. On failure no
    /// m4a is left behind.
    @discardableResult
    public static func convert(_ source: URL) throws -> URL {
        let destination = source.deletingPathExtension().appendingPathExtension("m4a")
        try? FileManager.default.removeItem(at: destination)
        do {
            try encode(source, to: destination)
            try verify(source: source, archived: destination)
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
        return destination
    }

    static func duration(of url: URL) throws -> Double {
        let file = try AVAudioFile(forReading: url)
        return Double(file.length) / file.fileFormat.sampleRate
    }

    static func verify(source: URL, archived: URL) throws {
        let sourceSeconds = try duration(of: source)
        let archivedSeconds = try duration(of: archived)
        guard abs(sourceSeconds - archivedSeconds) <= maxDurationDifference else {
            throw AudioArchiverError.durationMismatch(
                sourceSeconds: sourceSeconds,
                archivedSeconds: archivedSeconds
            )
        }
    }

    private static func encode(_ source: URL, to destination: URL) throws {
        let input = try AVAudioFile(forReading: source)
        let format = input.processingFormat
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: format.sampleRate,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: bitRate
        ]
        // The m4a is finalized when `output` is released at the end of this function.
        let output = try AVAudioFile(
            forWriting: destination,
            settings: settings,
            commonFormat: format.commonFormat,
            interleaved: format.isInterleaved
        )
        let chunk: AVAudioFrameCount = 1 << 16
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else {
            throw AudioArchiverError.cannotAllocateBuffer
        }
        while input.framePosition < input.length {
            try input.read(into: buffer, frameCount: chunk)
            guard buffer.frameLength > 0 else {
                break
            }
            try output.write(from: buffer)
        }
    }
}
