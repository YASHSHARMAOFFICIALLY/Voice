import FluidAudio
import Foundation

/// A stretch of audio attributed to one speaker. Times are relative to the start of the track.
public struct DiarizationSpan: Equatable, Sendable {
    public var speakerID: String
    public var startMs: Int
    public var endMs: Int

    public init(speakerID: String, startMs: Int, endMs: Int) {
        self.speakerID = speakerID
        self.startMs = startMs
        self.endMs = endMs
    }
}

public protocol Diarizer: Sendable {
    /// Finds who speaks when in 16 kHz mono samples.
    func diarize(samples: [Float]) async throws -> [DiarizationSpan]
}

public enum ExperimentalSettings {
    /// UserDefaults key. Off unless the user turns it on.
    public static let diarizationKey = SettingsKeys.experimentalDiarization

    public static func isDiarizationEnabled(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: diarizationKey)
    }
}

/// Renames `Others` segments to `Speaker 1`, `Speaker 2`… using diarization of the system track.
public enum SpeakerLabeler {
    /// - Parameters:
    ///   - spans: diarization of the system track, in track time.
    ///   - offsetMs: the system track's offset, which moves the spans onto the meeting's timeline.
    /// Each `Others` segment takes the speaker whose spans overlap it the longest. Speakers are
    /// numbered in the order they first speak. A segment that overlaps no span stays `Others`, and
    /// `You` segments are never touched.
    public static func relabel(
        _ segments: [TranscriptSegment],
        spans: [DiarizationSpan],
        offsetMs: Int = 0
    ) -> [TranscriptSegment] {
        let ordered = spans.sorted { $0.startMs < $1.startMs }
        var numbers: [String: Int] = [:]
        for span in ordered where numbers[span.speakerID] == nil {
            numbers[span.speakerID] = numbers.count + 1
        }
        return segments.map { segment in
            guard segment.speaker == TranscriptSegment.others else {
                return segment
            }
            var overlaps: [String: Int] = [:]
            for span in ordered {
                let start = max(segment.startMs, span.startMs + offsetMs)
                let end = min(segment.endMs, span.endMs + offsetMs)
                if end > start {
                    overlaps[span.speakerID, default: 0] += end - start
                }
            }
            // Ties go to the speaker who spoke first, so the result does not depend on dictionary order.
            let best = overlaps.max { first, second in
                (first.value, -(numbers[first.key] ?? 0)) < (second.value, -(numbers[second.key] ?? 0))
            }
            guard let best, let number = numbers[best.key] else {
                return segment
            }
            var relabeled = segment
            relabeled.speaker = "Speaker \(number)"
            return relabeled
        }
    }
}

/// Speaker diarization on this Mac through FluidAudio. Its models are downloaded on first use.
public actor FluidAudioDiarizer: Diarizer {
    private let modelsDirectory: URL
    private var manager: DiarizerManager?

    public init(modelsDirectory: URL) {
        self.modelsDirectory = modelsDirectory
    }

    public init(paths: AppPaths) {
        self.init(modelsDirectory: paths.modelsDir.appendingPathComponent("diarization", isDirectory: true))
    }

    public func diarize(samples: [Float]) async throws -> [DiarizationSpan] {
        guard !samples.isEmpty else {
            return []
        }
        let manager = try await loadedManager()
        let result = try manager.performCompleteDiarization(samples, sampleRate: 16000)
        return result.segments.map { segment in
            DiarizationSpan(
                speakerID: segment.speakerId,
                startMs: Int((segment.startTimeSeconds * 1000).rounded()),
                endMs: Int((segment.endTimeSeconds * 1000).rounded())
            )
        }
    }

    private func loadedManager() async throws -> DiarizerManager {
        if let manager {
            return manager
        }
        try FileManager.default.createDirectory(at: modelsDirectory, withIntermediateDirectories: true)
        let models = try await DiarizerModels.downloadIfNeeded(to: modelsDirectory)
        let created = DiarizerManager()
        created.initialize(models: models)
        manager = created
        return created
    }
}
