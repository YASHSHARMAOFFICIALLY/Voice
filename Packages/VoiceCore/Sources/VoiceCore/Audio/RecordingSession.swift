import Foundation

public enum RecordingSessionError: Error, Equatable {
    case alreadyRecording
    case notRecording
}

/// Records one meeting: creates its folder and database row, runs the mic and system captures into
/// per-track CAF files, and on stop stores the track offsets and the end time.
public final class RecordingSession: @unchecked Sendable {
    public static let micFileName = "mic.caf"
    public static let systemFileName = "system.caf"

    private let paths: AppPaths
    private let store: MeetingStore
    private let mic: AudioCaptureSource
    private let system: AudioCaptureSource?
    private let screenRecordingGranted: @Sendable () -> Bool
    private let now: @Sendable () -> Date

    private var meetingID: String?
    private var micWriter: AudioFileWriter?
    private var systemWriter: AudioFileWriter?
    private var micTap: LevelTap?
    private var systemTap: LevelTap?

    /// Pass `system: nil`, or return false from `screenRecordingGranted`, to record the mic only.
    public init(
        paths: AppPaths,
        store: MeetingStore,
        mic: AudioCaptureSource,
        system: AudioCaptureSource?,
        screenRecordingGranted: @escaping @Sendable () -> Bool,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.paths = paths
        self.store = store
        self.mic = mic
        self.system = system
        self.screenRecordingGranted = screenRecordingGranted
        self.now = now
    }

    public var isRecording: Bool {
        meetingID != nil
    }

    /// Current input levels for the level meters. Both are 0 when not recording.
    public var levels: RecordingLevels {
        RecordingLevels(mic: micTap?.level ?? 0, system: systemTap?.level ?? 0)
    }

    /// False when only the microphone is being recorded.
    public var hasSystemTrack: Bool {
        systemWriter != nil
    }

    @discardableResult
    public func start(meetingID: String, title: String, sourceApp: String? = nil) async throws -> Meeting {
        guard self.meetingID == nil else {
            throw RecordingSessionError.alreadyRecording
        }
        let folder = try paths.ensure(paths.recordingsDir(meetingID))
        let micURL = folder.appendingPathComponent(Self.micFileName)
        let micWriter = try AudioFileWriter(url: micURL)
        let micTap = LevelTap(next: micWriter)
        try await mic.start(sink: micTap)
        self.micWriter = micWriter
        self.micTap = micTap

        let systemURL = folder.appendingPathComponent(Self.systemFileName)
        let systemStarted = await startSystemCapture(to: systemURL)
        let meeting = Meeting(
            id: meetingID,
            title: title,
            startedAt: now(),
            sourceApp: sourceApp,
            micPath: paths.relative(micURL),
            systemPath: systemStarted ? paths.relative(systemURL) : nil,
            status: .recording
        )
        try store.create(meeting)
        self.meetingID = meetingID
        return meeting
    }

    @discardableResult
    public func stop() async throws -> Meeting {
        guard let meetingID else {
            throw RecordingSessionError.notRecording
        }
        await mic.stop()
        if systemWriter != nil {
            await system?.stop()
        }
        micWriter?.close()
        systemWriter?.close()
        try saveOffsets()
        let endedAt = now()
        try store.update(meetingID) { meeting in
            meeting.endedAt = endedAt
        }
        self.meetingID = nil
        micWriter = nil
        systemWriter = nil
        micTap = nil
        systemTap = nil
        guard let meeting = try store.fetch(meetingID) else {
            throw MeetingStoreError.notFound(meetingID)
        }
        return meeting
    }

    /// Stores the track offsets known so far. Live transcription calls this before each pass, so
    /// segments saved during the recording are already on the shared timeline.
    public func saveOffsets() throws {
        guard let meetingID else {
            return
        }
        let offsets = Self.offsets(
            micHostTimeNs: mic.firstSampleHostTimeNs,
            systemHostTimeNs: systemWriter != nil ? system?.firstSampleHostTimeNs : nil
        )
        try store.update(meetingID) { meeting in
            meeting.micOffsetMs = offsets.micMs
            meeting.systemOffsetMs = offsets.systemMs
        }
    }

    /// Each track's delay, in milliseconds, relative to whichever track produced audio first.
    /// A track that never produced audio gets 0.
    public static func offsets(
        micHostTimeNs: UInt64?,
        systemHostTimeNs: UInt64?
    ) -> (micMs: Int, systemMs: Int) {
        guard let micHostTimeNs, let systemHostTimeNs else {
            return (0, 0)
        }
        let earliest = min(micHostTimeNs, systemHostTimeNs)
        let micMs = Int((micHostTimeNs - earliest) / 1_000_000)
        let systemMs = Int((systemHostTimeNs - earliest) / 1_000_000)
        return (micMs, systemMs)
    }

    private func startSystemCapture(to url: URL) async -> Bool {
        guard let system, screenRecordingGranted() else {
            Log.audio.notice("Screen recording not granted; recording the microphone only")
            return false
        }
        do {
            let writer = try AudioFileWriter(url: url)
            let tap = LevelTap(next: writer)
            try await system.start(sink: tap)
            systemWriter = writer
            systemTap = tap
            return true
        } catch {
            Log.audio.error("System audio failed to start: \(error.localizedDescription, privacy: .public)")
            try? FileManager.default.removeItem(at: url)
            return false
        }
    }
}
