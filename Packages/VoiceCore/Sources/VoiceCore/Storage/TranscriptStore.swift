import Foundation
import GRDB

/// Which recording a segment came from.
public enum AudioTrack: String, CaseIterable, Sendable {
    case mic
    case system

    var progressColumn: String {
        switch self {
        case .mic:
            return "micDoneMs"
        case .system:
            return "systemDoneMs"
        }
    }
}

struct SegmentRecord: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "segments"

    var id: Int64?
    var meetingId: String
    var speaker: String
    var startMs: Int
    var endMs: Int
    var text: String

    init(_ segment: TranscriptSegment, meetingID: String) {
        meetingId = meetingID
        speaker = segment.speaker
        startMs = segment.startMs
        endMs = segment.endMs
        text = segment.text
    }

    var segment: TranscriptSegment {
        TranscriptSegment(speaker: speaker, startMs: startMs, endMs: endMs, text: text)
    }
}

/// Reads and writes a meeting's transcript segments.
public struct TranscriptStore: Sendable {
    let writer: any DatabaseWriter

    public init(database: AppDatabase) {
        self.writer = database.writer
    }

    public func append(_ segments: [TranscriptSegment], meetingID: String) throws {
        try writer.write { db in
            try Self.insert(segments, meetingID: meetingID, db: db)
        }
    }

    /// Appends one track's new segments and records how far that track has been transcribed, in one
    /// transaction. A crash can therefore never leave segments stored without the progress mark.
    public func append(
        _ segments: [TranscriptSegment],
        meetingID: String,
        track: AudioTrack,
        doneMs: Int
    ) throws {
        try writer.write { db in
            try Self.insert(segments, meetingID: meetingID, db: db)
            try db.execute(
                sql: "UPDATE meetings SET \(track.progressColumn) = ? WHERE id = ?",
                arguments: [doneMs, meetingID]
            )
        }
    }

    /// The transcript in time order. Segments with the same start keep their insertion order.
    public func segments(meetingID: String) throws -> [TranscriptSegment] {
        try writer.read { db in
            try SegmentRecord
                .filter(Column("meetingId") == meetingID)
                .order(Column("startMs"), Column("id"))
                .fetchAll(db)
                .map(\.segment)
        }
    }

    public func deleteAll(meetingID: String) throws {
        try writer.write { db in
            _ = try SegmentRecord.filter(Column("meetingId") == meetingID).deleteAll(db)
        }
    }

    /// Swaps the whole transcript for `segments` in one transaction.
    public func replaceAll(_ segments: [TranscriptSegment], meetingID: String) throws {
        try writer.write { db in
            _ = try SegmentRecord.filter(Column("meetingId") == meetingID).deleteAll(db)
            try Self.insert(segments, meetingID: meetingID, db: db)
        }
    }

    private static func insert(_ segments: [TranscriptSegment], meetingID: String, db: Database) throws {
        for segment in segments {
            try SegmentRecord(segment, meetingID: meetingID).insert(db)
        }
    }
}
