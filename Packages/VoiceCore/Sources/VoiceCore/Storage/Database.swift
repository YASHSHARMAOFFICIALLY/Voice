import Foundation
import GRDB

/// Owns the SQLite connection and the schema migrations.
public struct AppDatabase: Sendable {
    public let writer: any DatabaseWriter

    /// Opens (and migrates) the on-disk database at `url`.
    public init(url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let pool = try DatabasePool(path: url.path, configuration: Self.configuration())
        try self.init(writer: pool)
    }

    /// Wraps an existing connection and migrates it.
    public init(writer: any DatabaseWriter) throws {
        self.writer = writer
        try Self.migrator.migrate(writer)
    }

    /// A fresh in-memory database, for tests and previews.
    public static func inMemory() throws -> AppDatabase {
        try AppDatabase(writer: DatabaseQueue(configuration: configuration()))
    }

    private static func configuration() -> Configuration {
        var configuration = Configuration()
        configuration.foreignKeysEnabled = true
        return configuration
    }

    static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        #if DEBUG
        migrator.eraseDatabaseOnSchemaChange = true
        #endif
        migrator.registerMigration("v1") { db in
            try createMeetings(db)
        }
        migrator.registerMigration("v2") { db in
            try createSegments(db)
        }
        migrator.registerMigration("v3") { db in
            try createNotes(db)
        }
        migrator.registerMigration("v4") { db in
            try createSearch(db)
        }
        migrator.registerMigration("v6") { db in
            try db.create(table: "speakerNames") { table in
                table.column("meetingId", .text).notNull().references("meetings", onDelete: .cascade)
                table.column("speaker", .text).notNull()
                table.column("displayName", .text).notNull()
                table.primaryKey(["meetingId", "speaker"])
            }
        }
        // Registered after v6 because v6 shipped first; GRDB applies whatever is not yet applied.
        migrator.registerMigration("v5") { db in
            try createDictations(db)
        }
        return migrator
    }

    private static func createDictations(_ db: Database) throws {
        try db.create(table: "dictations") { table in
            table.autoIncrementedPrimaryKey("id")
            table.column("createdAt", .datetime).notNull()
            table.column("rawText", .text).notNull()
            table.column("finalText", .text).notNull()
            table.column("mode", .text).notNull()
            table.column("appBundleId", .text)
            table.column("durationMs", .integer).notNull()
            table.column("latencyMs", .integer)
        }
    }

    private static func createMeetings(_ db: Database) throws {
        let statuses = MeetingStatus.allCases.map { "'\($0.rawValue)'" }.joined(separator: ",")
        try db.create(table: "meetings") { table in
            table.primaryKey("id", .text)
            table.column("title", .text).notNull()
            table.column("startedAt", .datetime).notNull()
            table.column("endedAt", .datetime)
            table.column("sourceApp", .text)
            table.column("micPath", .text)
            table.column("systemPath", .text)
            table.column("micOffsetMs", .integer).notNull().defaults(to: 0)
            table.column("systemOffsetMs", .integer).notNull().defaults(to: 0)
            table.column("status", .text).notNull().check(sql: "status IN (\(statuses))")
            table.column("errorMessage", .text)
            table.column("userNotes", .text).notNull().defaults(to: "")
            table.column("createdAt", .datetime).notNull()
        }
    }

    private static func createNotes(_ db: Database) throws {
        try db.alter(table: "meetings") { table in
            table.add(column: "notesJSON", .text)
            table.add(column: "enhancedNotes", .text)
            table.add(column: "llmProvider", .text)
        }
        try db.create(table: "actionItems") { table in
            table.autoIncrementedPrimaryKey("id")
            table.column("meetingId", .text).notNull().references("meetings", onDelete: .cascade)
            table.column("text", .text).notNull()
            table.column("owner", .text)
            table.column("due", .text)
            table.column("done", .boolean).notNull().defaults(to: false)
        }
        try db.create(index: "actionItems_meetingId", on: "actionItems", columns: ["meetingId"])
    }

    /// Full-text indexes, kept in step with their tables by triggers. Rows that exist before the
    /// migration are indexed by `synchronize`.
    private static func createSearch(_ db: Database) throws {
        try db.create(virtualTable: "segmentsFts", using: FTS5()) { table in
            table.synchronize(withTable: "segments")
            table.tokenizer = .unicode61(diacritics: .remove)
            table.column("text")
        }
        try db.create(virtualTable: "meetingsFts", using: FTS5()) { table in
            table.synchronize(withTable: "meetings")
            table.tokenizer = .unicode61(diacritics: .remove)
            table.column("title")
            table.column("userNotes")
            table.column("enhancedNotes")
        }
    }

    private static func createSegments(_ db: Database) throws {
        try db.create(table: "segments") { table in
            table.autoIncrementedPrimaryKey("id")
            table.column("meetingId", .text).notNull().references("meetings", onDelete: .cascade)
            table.column("speaker", .text).notNull()
            table.column("startMs", .integer).notNull()
            table.column("endMs", .integer).notNull()
            table.column("text", .text).notNull()
        }
        try db.create(index: "segments_meetingId_startMs", on: "segments", columns: ["meetingId", "startMs"])
        // How far each track has been transcribed, in milliseconds of that track's audio.
        try db.alter(table: "meetings") { table in
            table.add(column: "micDoneMs", .integer).notNull().defaults(to: 0)
            table.add(column: "systemDoneMs", .integer).notNull().defaults(to: 0)
        }
    }
}
