import GRDB
import XCTest
@testable import VoiceCore

final class TranscriptStoreTests: XCTestCase {
    private var database: AppDatabase!
    private var meetings: MeetingStore!
    private var store: TranscriptStore!

    override func setUpWithError() throws {
        database = try AppDatabase.inMemory()
        meetings = MeetingStore(database: database)
        store = TranscriptStore(database: database)
        try meetings.create(Meeting(id: "m1", title: "A", startedAt: Date(timeIntervalSince1970: 1)))
        try meetings.create(Meeting(id: "m2", title: "B", startedAt: Date(timeIntervalSince1970: 2)))
    }

    private func segment(_ speaker: String, _ start: Int, _ text: String) -> TranscriptSegment {
        TranscriptSegment(speaker: speaker, startMs: start, endMs: start + 900, text: text)
    }

    func testAppendAndReadAreOrderedByStart() throws {
        try store.append([segment("You", 5000, "third"), segment("Others", 1000, "first")], meetingID: "m1")
        try store.append([segment("You", 3000, "second"), segment("Others", 9000, "fourth")], meetingID: "m1")
        let segments = try store.segments(meetingID: "m1")
        XCTAssertEqual(segments.map(\.text), ["first", "second", "third", "fourth"])
        XCTAssertEqual(segments[0], segment("Others", 1000, "first"))
    }

    func testEqualStartsKeepInsertionOrder() throws {
        try store.append([segment("Others", 1000, "a"), segment("You", 1000, "b")], meetingID: "m1")
        XCTAssertEqual(try store.segments(meetingID: "m1").map(\.text), ["a", "b"])
    }

    func testSegmentsAreScopedToTheirMeeting() throws {
        try store.append([segment("You", 0, "one")], meetingID: "m1")
        try store.append([segment("You", 0, "two")], meetingID: "m2")
        XCTAssertEqual(try store.segments(meetingID: "m1").map(\.text), ["one"])
        try store.deleteAll(meetingID: "m1")
        XCTAssertTrue(try store.segments(meetingID: "m1").isEmpty)
        XCTAssertEqual(try store.segments(meetingID: "m2").map(\.text), ["two"])
    }

    func testDeletingAMeetingCascadesToItsSegments() throws {
        try store.append([segment("You", 0, "one"), segment("Others", 500, "two")], meetingID: "m1")
        try store.append([segment("You", 0, "keep")], meetingID: "m2")
        try database.writer.write { db in
            _ = try Meeting.deleteOne(db, key: "m1")
        }
        let remaining = try database.writer.read { db in
            try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM segments")
        }
        XCTAssertEqual(remaining, 1)
        XCTAssertEqual(try store.segments(meetingID: "m2").map(\.text), ["keep"])
    }

    func testSegmentForUnknownMeetingIsRejected() {
        XCTAssertThrowsError(try store.append([segment("You", 0, "orphan")], meetingID: "nope"))
    }

    func testAppendWithProgressUpdatesOnlyThatTrack() throws {
        XCTAssertEqual(try meetings.fetch("m1")?.micDoneMs, 0)
        try store.append([segment("You", 0, "one")], meetingID: "m1", track: .mic, doneMs: 30_000)
        try store.append([], meetingID: "m1", track: .system, doneMs: 12_000)
        let meeting = try XCTUnwrap(try meetings.fetch("m1"))
        XCTAssertEqual(meeting.micDoneMs, 30_000)
        XCTAssertEqual(meeting.systemDoneMs, 12_000)
        XCTAssertEqual(try meetings.fetch("m2")?.micDoneMs, 0)
    }

    func testReplaceAll() throws {
        try store.append([segment("You", 0, "old")], meetingID: "m1")
        try store.replaceAll([segment("Others", 100, "new")], meetingID: "m1")
        XCTAssertEqual(try store.segments(meetingID: "m1"), [segment("Others", 100, "new")])
    }

    func testV1DatabaseMigratesToV2KeepingMeetings() throws {
        let queue = try DatabaseQueue()
        var v1Only = DatabaseMigrator()
        v1Only.registerMigration("v1") { db in
            try db.execute(sql: """
                CREATE TABLE meetings(id TEXT PRIMARY KEY, title TEXT NOT NULL, startedAt DATETIME NOT NULL,
                endedAt DATETIME, sourceApp TEXT, micPath TEXT, systemPath TEXT,
                micOffsetMs INTEGER NOT NULL DEFAULT 0, systemOffsetMs INTEGER NOT NULL DEFAULT 0,
                status TEXT NOT NULL, errorMessage TEXT, userNotes TEXT NOT NULL DEFAULT '',
                createdAt DATETIME NOT NULL)
                """)
            try db.execute(sql: """
                INSERT INTO meetings(id, title, startedAt, status, createdAt)
                VALUES ('old', 'Old', '2026-01-01 10:00:00.000', 'ready', '2026-01-01 10:00:00.000')
                """)
        }
        try v1Only.migrate(queue)
        var migrator = AppDatabase.migrator
        migrator.eraseDatabaseOnSchemaChange = false
        try migrator.migrate(queue)
        let old = try queue.read { db in
            try Meeting.fetchOne(db, key: "old")
        }
        XCTAssertEqual(old?.title, "Old")
        XCTAssertEqual(old?.micDoneMs, 0)
    }
}
