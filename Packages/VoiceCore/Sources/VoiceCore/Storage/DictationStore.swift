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

    /// p50 and p90 of key-up → inserted over the stored dictations, or nil when none has a latency.
    public func latencyStats() throws -> LatencyStats? {
        let values = try writer.read { db in
            try Int.fetchAll(db, sql: "SELECT latencyMs FROM dictations WHERE latencyMs IS NOT NULL")
        }
        return LatencyStats(values)
    }

    public func deleteAll() throws {
        _ = try writer.write { db in
            try Dictation.deleteAll(db)
        }
    }
}

public struct LatencyStats: Equatable, Sendable {
    public let count: Int
    public let p50Ms: Int
    public let p90Ms: Int

    public init?(_ values: [Int]) {
        guard !values.isEmpty else {
            return nil
        }
        let sorted = values.sorted()
        count = sorted.count
        p50Ms = Self.percentile(sorted, 0.5)
        p90Ms = Self.percentile(sorted, 0.9)
    }

    /// Nearest-rank percentile of an ascending list.
    static func percentile(_ sorted: [Int], _ fraction: Double) -> Int {
        let rank = Int((fraction * Double(sorted.count)).rounded(.up))
        return sorted[min(sorted.count - 1, max(0, rank - 1))]
    }

    public var summary: String {
        "\(count) dictations · p50 \(p50Ms) ms · p90 \(p90Ms) ms"
    }
}
