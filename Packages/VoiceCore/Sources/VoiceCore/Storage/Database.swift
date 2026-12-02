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
        return migrator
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
}
