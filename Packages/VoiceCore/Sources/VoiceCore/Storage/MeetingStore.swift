import Foundation
import GRDB

public enum MeetingStatus: String, Codable, CaseIterable, Sendable {
    case recording
    case interrupted
    case transcribing
    case summarizing
    case ready
    case failed
}

/// One row of the `meetings` table. Audio paths are relative to the data root.
public struct Meeting: Codable, Equatable, Identifiable, Sendable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "meetings"

    public var id: String
    public var title: String
    public var startedAt: Date
    public var endedAt: Date?
    public var sourceApp: String?
    public var micPath: String?
    public var systemPath: String?
    public var micOffsetMs: Int
    public var systemOffsetMs: Int
    public var status: MeetingStatus
    public var errorMessage: String?
    public var userNotes: String
    public var createdAt: Date
    /// How far each track has been transcribed, in milliseconds of that track's audio.
    public var micDoneMs: Int
    public var systemDoneMs: Int
    /// The structured notes as JSON (`MeetingNotes`), nil until notes are generated.
    public var notesJSON: String?
    /// The user's notes expanded with details from the transcript, as Markdown.
    public var enhancedNotes: String?
    /// Which LLM wrote the notes; see `LLMProvider`.
    public var llmProvider: String?

    /// False for a transcript-only meeting, which the UI offers to "Generate notes" for.
    public var hasNotes: Bool {
        notesJSON != nil
    }

    public init(
        id: String = UUID().uuidString,
        title: String,
        startedAt: Date,
        endedAt: Date? = nil,
        sourceApp: String? = nil,
        micPath: String? = nil,
        systemPath: String? = nil,
        micOffsetMs: Int = 0,
        systemOffsetMs: Int = 0,
        status: MeetingStatus = .recording,
        errorMessage: String? = nil,
        userNotes: String = "",
        createdAt: Date? = nil,
        micDoneMs: Int = 0,
        systemDoneMs: Int = 0,
        notesJSON: String? = nil,
        enhancedNotes: String? = nil,
        llmProvider: String? = nil
    ) {
        self.id = id
        self.title = title
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.sourceApp = sourceApp
        self.micPath = micPath
        self.systemPath = systemPath
        self.micOffsetMs = micOffsetMs
        self.systemOffsetMs = systemOffsetMs
        self.status = status
        self.errorMessage = errorMessage
        self.userNotes = userNotes
        self.createdAt = createdAt ?? startedAt
        self.micDoneMs = micDoneMs
        self.systemDoneMs = systemDoneMs
        self.notesJSON = notesJSON
        self.enhancedNotes = enhancedNotes
        self.llmProvider = llmProvider
    }
}

public enum MeetingStoreError: Error, Equatable {
    case notFound(String)
}

public struct MeetingStore: Sendable {
    let writer: any DatabaseWriter

    public init(database: AppDatabase) {
        self.writer = database.writer
    }

    public func create(_ meeting: Meeting) throws {
        try writer.write { db in
            try meeting.insert(db)
        }
    }

    public func fetch(_ id: String) throws -> Meeting? {
        try writer.read { db in
            try Meeting.fetchOne(db, key: id)
        }
    }

    /// All meetings, newest first.
    public func list() throws -> [Meeting] {
        try writer.read { db in
            try Meeting.order(Column("startedAt").desc).fetchAll(db)
        }
    }

    public func list(status: MeetingStatus) throws -> [Meeting] {
        try writer.read { db in
            try Meeting
                .filter(Column("status") == status.rawValue)
                .order(Column("startedAt").desc)
                .fetchAll(db)
        }
    }

    /// Calls `onChange` on the main queue with every meeting, newest first: once right away and
    /// again after each change. Observation stops when the returned value is released.
    public func observeList(
        onError: @escaping @Sendable (Error) -> Void = { _ in },
        onChange: @escaping @Sendable ([Meeting]) -> Void
    ) -> AnyDatabaseCancellable {
        ValueObservation
            .tracking { db in
                try Meeting.order(Column("startedAt").desc).fetchAll(db)
            }
            .start(in: writer, scheduling: .async(onQueue: .main), onError: onError, onChange: onChange)
    }

    /// Puts a `failed` meeting back in `transcribing` so it can be processed again. Returns false
    /// for a meeting in any other status.
    @discardableResult
    public func retry(_ id: String) throws -> Bool {
        try writer.write { db in
            guard var meeting = try Meeting.fetchOne(db, key: id) else {
                throw MeetingStoreError.notFound(id)
            }
            guard meeting.status == .failed else {
                return false
            }
            meeting.status = .transcribing
            meeting.errorMessage = nil
            try meeting.update(db)
            return true
        }
    }

    public func updateStatus(_ id: String, to status: MeetingStatus, errorMessage: String? = nil) throws {
        try update(id) { meeting in
            meeting.status = status
            meeting.errorMessage = errorMessage
        }
    }

    /// Loads the meeting, applies `change` and saves it, in one transaction.
    public func update(_ id: String, _ change: @Sendable (inout Meeting) -> Void) throws {
        try writer.write { db in
            guard var meeting = try Meeting.fetchOne(db, key: id) else {
                throw MeetingStoreError.notFound(id)
            }
            change(&meeting)
            try meeting.update(db)
        }
    }

    /// Crash recovery, for launch: no recording can be running yet, so every meeting still in
    /// `recording` was cut off by a crash or a kill. Each is marked `interrupted`, gets its end
    /// time from the length of its CAF files (readable even though they were never closed), and
    /// moves to `transcribing`. A meeting with no readable audio becomes `failed`.
    ///
    /// - Returns: the IDs now waiting in `transcribing`.
    @discardableResult
    public func recoverInterrupted(
        paths: AppPaths,
        reader: AudioTrackReading = AudioTrackReader()
    ) throws -> [String] {
        let cutOff = try list(status: .recording)
        for meeting in cutOff {
            try updateStatus(meeting.id, to: .interrupted)
        }
        var recovered: [String] = []
        for meeting in try list(status: .interrupted) {
            let micMs = Self.durationMs(meeting.micPath, paths: paths, reader: reader)
            let systemMs = Self.durationMs(meeting.systemPath, paths: paths, reader: reader)
            let durationMs = max(
                (micMs ?? 0) + meeting.micOffsetMs,
                (systemMs ?? 0) + meeting.systemOffsetMs
            )
            let hasAudio = (micMs ?? 0) > 0 || (systemMs ?? 0) > 0
            try update(meeting.id) { meeting in
                if micMs == nil {
                    meeting.micPath = nil
                }
                if systemMs == nil {
                    meeting.systemPath = nil
                }
                meeting.endedAt = meeting.startedAt.addingTimeInterval(Double(durationMs) / 1000)
                meeting.status = hasAudio ? .transcribing : .failed
                meeting.errorMessage = hasAudio ? nil : Self.noAudioMessage
            }
            if hasAudio {
                recovered.append(meeting.id)
            }
        }
        return recovered
    }

    static let noAudioMessage = "The recording was interrupted before any audio was saved."

    /// Nil when the track is missing or unreadable.
    private static func durationMs(_ path: String?, paths: AppPaths, reader: AudioTrackReading) -> Int? {
        guard let path else {
            return nil
        }
        return try? reader.durationMs(of: paths.absolute(path))
    }
}
