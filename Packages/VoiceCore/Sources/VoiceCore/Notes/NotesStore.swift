import Foundation
import GRDB

/// One row of the `actionItems` table.
public struct ActionItemRecord: Codable, Equatable, Identifiable, Sendable, FetchableRecord,
    MutablePersistableRecord {
    public static let databaseTableName = "actionItems"

    public var id: Int64?
    public var meetingId: String
    public var text: String
    public var owner: String?
    public var due: String?
    public var done: Bool

    public init(
        id: Int64? = nil,
        meetingId: String,
        text: String,
        owner: String? = nil,
        due: String? = nil,
        done: Bool = false
    ) {
        self.id = id
        self.meetingId = meetingId
        self.text = text
        self.owner = owner
        self.due = due
        self.done = done
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }
}

/// The LLM used for a meeting's notes: the client, the provider name stored with the notes, and
/// how much transcript fits one request.
public struct NotesLLM: Sendable {
    public let client: LLMClient
    public let provider: String
    public let maxChunkTokens: Int

    public init(client: LLMClient, provider: String, maxChunkTokens: Int) {
        self.client = client
        self.provider = provider
        self.maxChunkTokens = maxChunkTokens
    }
}

/// Reads and writes a meeting's generated notes and action items.
public struct NotesStore: Sendable {
    let writer: any DatabaseWriter

    public init(database: AppDatabase) {
        self.writer = database.writer
    }

    /// Stores the notes and replaces the meeting's action items, in one transaction. An item whose
    /// text is unchanged keeps its `done` flag, so regenerating does not untick finished work.
    public func save(
        _ notes: MeetingNotes,
        enhancedNotes: String?,
        provider: String,
        meetingID: String
    ) throws {
        let json = try Summarizer.encode(notes)
        try writer.write { db in
            guard var meeting = try Meeting.fetchOne(db, key: meetingID) else {
                throw MeetingStoreError.notFound(meetingID)
            }
            meeting.notesJSON = json
            meeting.enhancedNotes = enhancedNotes
            meeting.llmProvider = provider
            try meeting.update(db)

            let existing = try ActionItemRecord
                .filter(Column("meetingId") == meetingID)
                .fetchAll(db)
            let finished = Set(existing.filter(\.done).map(\.text))
            try ActionItemRecord.filter(Column("meetingId") == meetingID).deleteAll(db)
            for item in notes.actionItems {
                var record = ActionItemRecord(
                    meetingId: meetingID,
                    text: item.text,
                    owner: item.owner,
                    due: item.due,
                    done: finished.contains(item.text)
                )
                try record.insert(db)
            }
        }
    }

    public func notes(meetingID: String) throws -> MeetingNotes? {
        let json = try writer.read { db in
            try Meeting.fetchOne(db, key: meetingID)?.notesJSON
        }
        guard let json else {
            return nil
        }
        return try JSONDecoder().decode(MeetingNotes.self, from: Data(json.utf8))
    }

    /// In the order the notes listed them.
    public func actionItems(meetingID: String) throws -> [ActionItemRecord] {
        try writer.read { db in
            try ActionItemRecord
                .filter(Column("meetingId") == meetingID)
                .order(Column("id"))
                .fetchAll(db)
        }
    }

    public func setDone(_ done: Bool, actionItemID: Int64) throws {
        try writer.write { db in
            try db.execute(
                sql: "UPDATE actionItems SET done = ? WHERE id = ?",
                arguments: [done, actionItemID]
            )
        }
    }
}
