import Foundation

/// Turns a recorded meeting into a stored transcript, then into notes when an LLM is available.
///
/// Each track is transcribed in windows. A window's segments and the track's progress mark are
/// saved in one transaction, so a run that dies part-way resumes after the last saved window and
/// never stores a segment twice.
public actor MeetingProcessor {
    public static let defaultWindowMs = 5 * 60 * 1000

    private let paths: AppPaths
    private let meetings: MeetingStore
    private let transcripts: TranscriptStore
    private let notes: NotesStore
    private let notesLLM: @Sendable () async -> NotesLLM?
    private let jobs: JobQueue?
    private let transcriber: Transcriber
    private let reader: AudioTrackReading
    private let options: @Sendable () -> TranscriptionOptions
    private let windowMs: Int
    private let archiver: AudioArchiver?
    private let diarizer: Diarizer?
    private let diarizationEnabled: @Sendable () -> Bool
    private let filter = HallucinationFilter()
    private let merger = TranscriptMerger()
    private var livePasses: [String: Task<Void, Never>] = [:]

    /// The most audio one live pass reads per track, so a slow model cannot make it read an hour.
    public static let liveReadLimitMs = 5 * 60 * 1000

    public init(
        paths: AppPaths,
        database: AppDatabase,
        transcriber: Transcriber,
        reader: AudioTrackReading = AudioTrackReader(),
        windowMs: Int = MeetingProcessor.defaultWindowMs,
        archiveAudio: Bool = false,
        diarizer: Diarizer? = nil,
        diarizationEnabled: @escaping @Sendable () -> Bool = { ExperimentalSettings.isDiarizationEnabled() },
        options: @escaping @Sendable () -> TranscriptionOptions = { TranscriptionOptions() },
        notesLLM: @escaping @Sendable () async -> NotesLLM? = { nil },
        jobs: JobQueue? = nil
    ) {
        self.jobs = jobs
        self.paths = paths
        self.meetings = MeetingStore(database: database)
        self.transcripts = TranscriptStore(database: database)
        self.notes = NotesStore(database: database)
        self.notesLLM = notesLLM
        self.transcriber = transcriber
        self.reader = reader
        self.windowMs = max(1000, windowMs)
        self.options = options
        self.diarizer = diarizer
        self.diarizationEnabled = diarizationEnabled
        self.archiver = archiveAudio ? AudioArchiver(paths: paths, meetings: meetings) : nil
    }

    /// Moves a `transcribing` meeting through `summarizing` to `ready`, or to `failed` with the
    /// reason stored when transcription fails. A meeting already in `summarizing` only gets its
    /// notes. Meetings in any other status are left alone, so calling this twice is harmless. A
    /// cancelled run leaves the meeting where it was, to be resumed later.
    @discardableResult
    public func process(_ meetingID: String) async throws -> MeetingStatus {
        guard let meeting = try meetings.fetch(meetingID) else {
            throw MeetingStoreError.notFound(meetingID)
        }
        if meeting.status == .summarizing {
            return try await summarize(meetingID)
        }
        guard meeting.status == .transcribing else {
            return meeting.status
        }
        // A live pass still running must finish first, or both would transcribe the same audio.
        await livePasses[meetingID]?.value
        guard let meeting = try meetings.fetch(meetingID) else {
            throw MeetingStoreError.notFound(meetingID)
        }
        do {
            for track in AudioTrack.allCases {
                try await transcribe(track, of: meeting)
            }
            var merged = merger.dropEchoes(in: try transcripts.segments(meetingID: meetingID))
            merged = await labelRemoteSpeakers(merged, of: meeting)
            try transcripts.replaceAll(merged, meetingID: meetingID)
            try meetings.updateStatus(meetingID, to: .summarizing)
            Log.transcription.notice("Meeting transcribed, \(merged.count) segments")
            // The transcript is safe, so the large CAF files can become small m4a files.
            _ = try? archiver?.archive(meetingID: meetingID)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            Log.transcription.error("Transcription failed: \(error.localizedDescription, privacy: .public)")
            try meetings.updateStatus(meetingID, to: .failed, errorMessage: error.localizedDescription)
            return .failed
        }
        return try await summarize(meetingID)
    }

    /// Reruns only the notes stage of a `ready` meeting, replacing its notes and action items.
    /// Without an LLM the meeting is left as it was.
    @discardableResult
    public func regenerateNotes(_ meetingID: String) async throws -> MeetingStatus {
        guard let meeting = try meetings.fetch(meetingID) else {
            throw MeetingStoreError.notFound(meetingID)
        }
        guard meeting.status == .ready || meeting.status == .summarizing else {
            return meeting.status
        }
        try meetings.updateStatus(meetingID, to: .summarizing)
        return try await summarize(meetingID)
    }

    /// The `summarizing` stage. It always ends in `ready`: with no LLM, an empty transcript or an
    /// LLM error the meeting keeps its transcript and whatever notes it already had.
    private func summarize(_ meetingID: String) async throws -> MeetingStatus {
        guard let meeting = try meetings.fetch(meetingID) else {
            throw MeetingStoreError.notFound(meetingID)
        }
        let segments = try transcripts.segments(meetingID: meetingID)
        guard !segments.isEmpty, let llm = await notesLLM() else {
            try meetings.updateStatus(meetingID, to: .ready)
            return .ready
        }
        do {
            let (summary, enhanced) = try await jobs.runQueued(.summarization) {
                let summary = try await Summarizer(client: llm.client, maxChunkTokens: llm.maxChunkTokens)
                    .summarize(segments)
                let enhancer = NotesEnhancer(client: llm.client, maxTranscriptTokens: llm.maxChunkTokens)
                let enhanced = try await enhancer.enhance(
                    userNotes: meeting.userNotes,
                    segments: segments,
                    notes: summary
                )
                return (summary, enhanced)
            }
            try Task.checkCancellation()
            try notes.save(
                summary,
                enhancedNotes: enhanced.isEmpty ? nil : enhanced,
                provider: llm.provider,
                meetingID: meetingID
            )
            try meetings.updateStatus(meetingID, to: .ready)
            Log.notes.notice("Notes generated, \(summary.actionItems.count) action items")
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            Log.notes.error("Notes failed: \(error.localizedDescription, privacy: .public)")
            let message = Self.notesFailedPrefix + error.localizedDescription
            try meetings.updateStatus(meetingID, to: .ready, errorMessage: message)
        }
        return .ready
    }

    public static let notesFailedPrefix = "Notes could not be generated: "

    /// Transcribes what has been recorded so far of a meeting that is still `recording`, in chunks
    /// cut at quiet points by `ChunkPlanner`. Call every 30 s; on stop `process` only has the tail
    /// left. Errors are logged and retried by the next pass.
    public func transcribeLive(_ meetingID: String) async {
        if let running = livePasses[meetingID] {
            await running.value
            return
        }
        let pass = Task(priority: .utility) {
            do {
                for track in AudioTrack.allCases {
                    try await self.transcribeLive(track, meetingID: meetingID)
                }
            } catch {
                Log.transcription.error("Live pass failed: \(error.localizedDescription, privacy: .public)")
            }
        }
        livePasses[meetingID] = pass
        await pass.value
        livePasses[meetingID] = nil
    }

    private func transcribeLive(_ track: AudioTrack, meetingID: String) async throws {
        guard let meeting = try meetings.fetch(meetingID), meeting.status == .recording,
              let relativePath = track == .mic ? meeting.micPath : meeting.systemPath
        else {
            return
        }
        let url = paths.absolute(relativePath)
        let doneMs = track == .mic ? meeting.micDoneMs : meeting.systemDoneMs
        let endMs = min(try reader.durationMs(of: url), doneMs + Self.liveReadLimitMs)
        guard endMs - doneMs >= ChunkPlanner.maxChunkFrames / framesPerMs else {
            return
        }
        let samples = try reader.samples(of: url, fromMs: doneMs, toMs: endMs)
        let chunks = ChunkPlanner.plan(
            frameCount: samples.count,
            energy: ChunkPlanner.energy(of: samples),
            progressMark: 0
        )
        for chunk in chunks {
            // Stop as soon as the recording ends, so `process` can take over without waiting long.
            guard try meetings.fetch(meetingID)?.status == .recording else {
                return
            }
            try await transcribeWindow(
                Array(samples[chunk]),
                window: (doneMs + chunk.lowerBound / framesPerMs)..<(doneMs + chunk.upperBound / framesPerMs),
                track: track,
                of: meeting,
                kind: .liveChunk
            )
        }
    }

    /// Processes every meeting left in `transcribing` or `summarizing`, oldest first. Call on launch.
    public func resumePending() async {
        let transcribing = (try? meetings.list(status: .transcribing)) ?? []
        let summarizing = (try? meetings.list(status: .summarizing)) ?? []
        for meeting in transcribing.reversed() + summarizing.reversed() {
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

    private let framesPerMs = ChunkPlanner.sampleRate / 1000

    private func transcribe(_ track: AudioTrack, of meeting: Meeting) async throws {
        guard let relativePath = track == .mic ? meeting.micPath : meeting.systemPath else {
            return
        }
        let url = paths.absolute(relativePath)
        let durationMs = try reader.durationMs(of: url)
        var doneMs = track == .mic ? meeting.micDoneMs : meeting.systemDoneMs
        while doneMs < durationMs {
            try Task.checkCancellation()
            let endMs = min(doneMs + windowMs, durationMs)
            let samples = try reader.samples(of: url, fromMs: doneMs, toMs: endMs)
            let window = doneMs..<endMs
            try await transcribeWindow(samples, window: window, track: track, of: meeting, kind: .postMeeting)
            doneMs = endMs
        }
    }

    /// Transcribes one window and saves its segments together with the track's progress mark.
    private func transcribeWindow(
        _ samples: [Float],
        window: Range<Int>,
        track: AudioTrack,
        of meeting: Meeting,
        kind: JobKind
    ) async throws {
        let isMic = track == .mic
        let speaker = isMic ? TranscriptSegment.you : TranscriptSegment.others
        let raw = try await jobs.runQueued(kind) { [transcriber, options] in
            try await transcriber.transcribe(samples: samples, options: options())
        }
        let shiftMs = window.lowerBound + (isMic ? meeting.micOffsetMs : meeting.systemOffsetMs)
        let segments = filter.filter(raw).map { segment in
            TranscriptSegment(
                speaker: speaker,
                startMs: segment.startMs + shiftMs,
                endMs: segment.endMs + shiftMs,
                text: segment.text
            )
        }
        try transcripts.append(segments, meetingID: meeting.id, track: track, doneMs: window.upperBound)
    }
}
