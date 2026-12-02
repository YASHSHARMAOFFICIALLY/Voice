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
