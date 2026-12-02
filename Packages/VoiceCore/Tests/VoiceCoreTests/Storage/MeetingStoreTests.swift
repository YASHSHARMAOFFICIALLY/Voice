import GRDB
import XCTest
@testable import VoiceCore

final class MeetingStoreTests: XCTestCase {
    private func makeStore() throws -> MeetingStore {
        MeetingStore(database: try AppDatabase.inMemory())
    }

    private let start = Date(timeIntervalSince1970: 1_700_000_000)

    func testCreateAndFetch() throws {
        let store = try makeStore()
        let meeting = Meeting(id: "m1", title: "Budget", startedAt: start, micPath: "Recordings/m1/mic.caf")
        try store.create(meeting)
        let fetched = try XCTUnwrap(store.fetch("m1"))
        XCTAssertEqual(fetched, meeting)
        XCTAssertEqual(fetched.status, .recording)
        XCTAssertEqual(fetched.userNotes, "")
        XCTAssertNil(try store.fetch("missing"))
    }

    func testUpdateStatus() throws {
        let store = try makeStore()
        try store.create(Meeting(id: "m1", title: "A", startedAt: start))
        try store.updateStatus("m1", to: .transcribing)
        XCTAssertEqual(try store.fetch("m1")?.status, .transcribing)
        try store.updateStatus("m1", to: .failed, errorMessage: "model missing")
        let failed = try XCTUnwrap(store.fetch("m1"))
        XCTAssertEqual(failed.status, .failed)
        XCTAssertEqual(failed.errorMessage, "model missing")
    }

    func testUpdateMissingMeetingThrows() throws {
        let store = try makeStore()
        XCTAssertThrowsError(try store.updateStatus("nope", to: .ready)) { error in
            XCTAssertEqual(error as? MeetingStoreError, .notFound("nope"))
        }
    }

    func testListIsNewestFirstAndFiltersByStatus() throws {
        let store = try makeStore()
        try store.create(Meeting(id: "old", title: "Old", startedAt: start, status: .ready))
        try store.create(Meeting(id: "new", title: "New", startedAt: start.addingTimeInterval(60)))
        XCTAssertEqual(try store.list().map(\.id), ["new", "old"])
        XCTAssertEqual(try store.list(status: .ready).map(\.id), ["old"])
    }

    func testInvalidStatusIsRejectedByCheckConstraint() throws {
        let database = try AppDatabase.inMemory()
        let store = MeetingStore(database: database)
        try store.create(Meeting(id: "m1", title: "A", startedAt: start))
        XCTAssertThrowsError(
            try database.writer.write { db in
                try db.execute(sql: "UPDATE meetings SET status = 'bogus' WHERE id = 'm1'")
            }
        ) { error in
            XCTAssertEqual((error as? DatabaseError)?.resultCode, .SQLITE_CONSTRAINT)
        }
        XCTAssertEqual(try store.fetch("m1")?.status, .recording)
    }

    func testOnDiskDatabaseOpensAndPersists() throws {
        let url = AudioTestSupport.tempURL("voice.sqlite")
        let first = MeetingStore(database: try AppDatabase(url: url))
        try first.create(Meeting(id: "m1", title: "A", startedAt: start))
        XCTAssertEqual(try MeetingStore(database: AppDatabase(url: url)).list().count, 1)
    }
}
