import Foundation
import GRDB

/// One finished dictation. Kept only on this Mac, and only the most recent `DictationStore.limit`.
public struct Dictation: Codable, Equatable, Identifiable, Sendable, FetchableRecord,
    MutablePersistableRecord {
    public static let databaseTableName = "dictations"

    public var id: Int64?
    public var createdAt: Date
    /// What Whisper returned.
    public var rawText: String
    /// What was inserted.
    public var finalText: String
    public var mode: String
    /// The app that was frontmost.
    public var appBundleId: String?
    /// Length of the recording.
    public var durationMs: Int
    /// Key-up to inserted.
    public var latencyMs: Int?

    public init(
        id: Int64? = nil,
        createdAt: Date = Date(),
        rawText: String,
        finalText: String,
        mode: String,
        appBundleId: String? = nil,
        durationMs: Int,
        latencyMs: Int? = nil
    ) {
        self.id = id
        self.createdAt = createdAt
        self.rawText = rawText
        self.finalText = finalText
        self.mode = mode
        self.appBundleId = appBundleId
        self.durationMs = durationMs
        self.latencyMs = latencyMs
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }
}

public struct DictationStore: Sendable {
    /// How many dictations are kept.
    public static let limit = 200

    let writer: any DatabaseWriter

    public init(database: AppDatabase) {
        writer = database.writer
    }

    /// Stores the dictation and drops everything older than the newest `limit`.
    @discardableResult
    public func insert(_ dictation: Dictation) throws -> Dictation {
        try writer.write { db in
            var record = dictation
            try record.insert(db)
            try db.execute(
                sql: """
                    DELETE FROM dictations WHERE id NOT IN (
                        SELECT id FROM dictations ORDER BY id DESC LIMIT ?
                    )
                    """,
                arguments: [Self.limit]
            )
            return record
        }
    }

    public func latest() throws -> Dictation? {
        try writer.read { db in
            try Dictation.order(Column("id").desc).fetchOne(db)
        }
    }

    /// Newest first.
    public func all() throws -> [Dictation] {
        try writer.read { db in
            try Dictation.order(Column("id").desc).fetchAll(db)
        }
    }

    public func count() throws -> Int {
        try writer.read { db in
            try Dictation.fetchCount(db)
        }
    }

    public func deleteAll() throws {
        _ = try writer.write { db in
            try Dictation.deleteAll(db)
        }
    }
}
