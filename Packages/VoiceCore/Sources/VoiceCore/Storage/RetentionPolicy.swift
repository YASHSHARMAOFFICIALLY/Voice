import Foundation

/// Deletes the audio of old meetings and keeps their transcripts and notes.
public struct RetentionPolicy: Equatable, Sendable {
    /// Audio older than this many days is deleted. 0 means never.
    public var days: Int

    public init(days: Int) {
        self.days = max(0, days)
    }

    public static func load(_ defaults: UserDefaults = .standard) -> RetentionPolicy {
        RetentionPolicy(days: defaults.integer(forKey: SettingsKeys.audioRetentionDays))
    }

    /// The meetings whose audio is due for deletion: finished (`ready`), still holding audio, and
    /// ended more than `days` days before `now`. Unfinished meetings keep their audio, because it
    /// is still needed to transcribe them.
    public func expired(_ meetings: [Meeting], now: Date = Date()) -> [Meeting] {
        guard days > 0 else {
            return []
        }
        let cutoff = now.addingTimeInterval(-Double(days) * 86_400)
        return meetings.filter { meeting in
            meeting.status == .ready
                && (meeting.micPath != nil || meeting.systemPath != nil)
                && (meeting.endedAt ?? meeting.startedAt) < cutoff
        }
    }

    /// Deletes the audio files of the expired meetings and clears their paths. Returns their IDs.
    @discardableResult
    public func apply(store: MeetingStore, paths: AppPaths, now: Date = Date()) throws -> [String] {
        let due = expired(try store.list(), now: now)
        for meeting in due {
            // Clear the paths first: a row must never point at a file that is gone.
            try store.update(meeting.id) { row in
                row.micPath = nil
                row.systemPath = nil
            }
            let folder = paths.recordingsDir(meeting.id)
            if FileManager.default.fileExists(atPath: folder.path) {
                try FileManager.default.removeItem(at: folder)
            }
        }
        if !due.isEmpty {
            Log.storage.notice("Retention removed the audio of \(due.count) meeting(s)")
        }
        return due.map(\.id)
    }
}

/// The housekeeping run at launch and every 24 hours: compress finished recordings to AAC, then
/// delete audio past the retention period.
public struct StorageJob: Sendable {
    public static let interval: TimeInterval = 24 * 60 * 60

    public struct Result: Equatable, Sendable {
        public var archivedMeetings = 0
        public var expiredMeetings = 0
        public var bytesFreed: Int64 = 0
    }

    private let paths: AppPaths
    private let store: MeetingStore

    public init(paths: AppPaths, store: MeetingStore) {
        self.paths = paths
        self.store = store
    }

    /// Only `ready` meetings are archived: anything earlier may still need its CAF for transcription.
    public func run(policy: RetentionPolicy = .load(), now: Date = Date()) throws -> Result {
        var result = Result()
        let before = DiskUsage.bytes(at: paths.recordingsRoot)
        let archiver = AudioArchiver(paths: paths, meetings: store)
        for meeting in try store.list(status: .ready) where Self.hasCAF(meeting) {
            if try !archiver.archive(meetingID: meeting.id).isEmpty {
                result.archivedMeetings += 1
            }
        }
        result.expiredMeetings = try policy.apply(store: store, paths: paths, now: now).count
        result.bytesFreed = max(0, before - DiskUsage.bytes(at: paths.recordingsRoot))
        let freed = DiskUsage.formatted(result.bytesFreed)
        Log.storage.notice(
            """
            Storage job: archived \(result.archivedMeetings), expired \(result.expiredMeetings), \
            freed \(freed, privacy: .public)
            """
        )
        return result
    }

    private static func hasCAF(_ meeting: Meeting) -> Bool {
        [meeting.micPath, meeting.systemPath].contains { $0?.lowercased().hasSuffix(".caf") == true }
    }
}
