import Foundation

/// Turns a recorded meeting into a stored transcript.
///
/// Each track is transcribed in windows. A window's segments and the track's progress mark are
/// saved in one transaction, so a run that dies part-way resumes after the last saved window and
/// never stores a segment twice.
public actor MeetingProcessor {
    public static let defaultWindowMs = 5 * 60 * 1000

    private let paths: AppPaths
    private let meetings: MeetingStore
    private let transcripts: TranscriptStore
    private let transcriber: Transcriber
    private let reader: AudioTrackReading
    private let options: @Sendable () -> TranscriptionOptions
    private let windowMs: Int
    private let archiver: AudioArchiver?
    private let diarizer: Diarizer?
    private let diarizationEnabled: @Sendable () -> Bool
    private let filter = HallucinationFilter()
    private let merger = TranscriptMerger()

    public init(
        paths: AppPaths,
        database: AppDatabase,
        transcriber: Transcriber,
        reader: AudioTrackReading = AudioTrackReader(),
        windowMs: Int = MeetingProcessor.defaultWindowMs,
        archiveAudio: Bool = false,
        diarizer: Diarizer? = nil,
        diarizationEnabled: @escaping @Sendable () -> Bool = { ExperimentalSettings.isDiarizationEnabled() },
        options: @escaping @Sendable () -> TranscriptionOptions = { TranscriptionOptions() }
    ) {
        self.paths = paths
        self.meetings = MeetingStore(database: database)
        self.transcripts = TranscriptStore(database: database)
        self.transcriber = transcriber
        self.reader = reader
        self.windowMs = max(1000, windowMs)
        self.options = options
        self.diarizer = diarizer
        self.diarizationEnabled = diarizationEnabled
        self.archiver = archiveAudio ? AudioArchiver(paths: paths, meetings: meetings) : nil
    }

    /// Moves a `transcribing` meeting to `ready`, or to `failed` with the reason stored. Meetings in
    /// any other status are left alone, so calling this twice is harmless. A cancelled run leaves the
    /// meeting in `transcribing` to be resumed later.
    @discardableResult
    public func process(_ meetingID: String) async throws -> MeetingStatus {
        guard let meeting = try meetings.fetch(meetingID) else {
            throw MeetingStoreError.notFound(meetingID)
        }
        guard meeting.status == .transcribing else {
            return meeting.status
        }
        do {
            for track in AudioTrack.allCases {
                try await transcribe(track, of: meeting)
            }
            var merged = merger.dropEchoes(in: try transcripts.segments(meetingID: meetingID))
            merged = await labelRemoteSpeakers(merged, of: meeting)
            try transcripts.replaceAll(merged, meetingID: meetingID)
            try meetings.updateStatus(meetingID, to: .ready)
            Log.transcription.notice("Meeting transcribed, \(merged.count) segments")
            // The transcript is safe, so the large CAF files can become small m4a files.
            _ = try? archiver?.archive(meetingID: meetingID)
            return .ready
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            Log.transcription.error("Transcription failed: \(error.localizedDescription, privacy: .public)")
            try meetings.updateStatus(meetingID, to: .failed, errorMessage: error.localizedDescription)
            return .failed
        }
    }

    /// Processes every meeting left in `transcribing`, oldest first. Call on launch.
    public func resumePending() async {
        let pending = (try? meetings.list(status: .transcribing)) ?? []
        for meeting in pending.reversed() {
            _ = try? await process(meeting.id)
        }
    }

    /// Experimental: splits `Others` into `Speaker 1`, `Speaker 2`… A failure keeps `Others`.
    private func labelRemoteSpeakers(
        _ segments: [TranscriptSegment],
        of meeting: Meeting
    ) async -> [TranscriptSegment] {
        guard let diarizer, diarizationEnabled(), let systemPath = meeting.systemPath else {
            return segments
        }
        do {
            let url = paths.absolute(systemPath)
            let samples = try reader.samples(of: url, fromMs: 0, toMs: try reader.durationMs(of: url))
            let spans = try await diarizer.diarize(samples: samples)
            return SpeakerLabeler.relabel(segments, spans: spans, offsetMs: meeting.systemOffsetMs)
        } catch {
            Log.transcription.error("Diarization failed: \(error.localizedDescription, privacy: .public)")
            return segments
        }
    }

    private func transcribe(_ track: AudioTrack, of meeting: Meeting) async throws {
        let isMic = track == .mic
        guard let relativePath = isMic ? meeting.micPath : meeting.systemPath else {
            return
        }
        let url = paths.absolute(relativePath)
        let durationMs = try reader.durationMs(of: url)
        let offsetMs = isMic ? meeting.micOffsetMs : meeting.systemOffsetMs
        let speaker = isMic ? TranscriptSegment.you : TranscriptSegment.others
        var doneMs = isMic ? meeting.micDoneMs : meeting.systemDoneMs
        while doneMs < durationMs {
            try Task.checkCancellation()
            let endMs = min(doneMs + windowMs, durationMs)
            let samples = try reader.samples(of: url, fromMs: doneMs, toMs: endMs)
            let raw = try await transcriber.transcribe(samples: samples, options: options())
            let shiftMs = doneMs + offsetMs
            let segments = filter.filter(raw).map { segment in
                TranscriptSegment(
                    speaker: speaker,
                    startMs: segment.startMs + shiftMs,
                    endMs: segment.endMs + shiftMs,
                    text: segment.text
                )
            }
            try transcripts.append(segments, meetingID: meeting.id, track: track, doneMs: endMs)
            doneMs = endMs
        }
    }
}
