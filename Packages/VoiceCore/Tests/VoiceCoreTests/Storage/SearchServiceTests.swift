import GRDB
import XCTest
@testable import VoiceCore

final class SearchServiceTests: XCTestCase {
    private var database: AppDatabase!
    private var meetings: MeetingStore!
    private var transcripts: TranscriptStore!
    private var search: SearchService!

    override func setUpWithError() throws {
        database = try AppDatabase.inMemory()
        meetings = MeetingStore(database: database)
        transcripts = TranscriptStore(database: database)
        search = SearchService(database: database)
        try add("standup", title: "Weekly standup", lines: [
            (0, "Good morning everyone."),
            (61_000, "The budget for the launch is approved."),
            (125_000, "We ship the café menu on Friday.")
        ])
        try add("roadmap", title: "Roadmap planning", lines: [
            (0, "Let's talk about hiring."),
            (30_000, "No budget change this quarter, the budget stays.")
        ])
    }

    private func add(_ id: String, title: String, lines: [(Int, String)]) throws {
        try meetings.create(Meeting(id: id, title: title, startedAt: Date(), status: .ready))
        let segments = lines.map {
            TranscriptSegment(speaker: "You", startMs: $0.0, endMs: $0.0 + 2000, text: $0.1)
        }
        try transcripts.append(segments, meetingID: id)
    }

    func testTranscriptWordHitReturnsTheMeetingWithAHighlightedSnippet() throws {
        let results = try search.search("launch")
        XCTAssertEqual(results.map(\.meetingID), ["standup"])
        XCTAssertEqual(results.first?.source, .transcript)
        XCTAssertEqual(results.first?.startMs, 61_000)
        XCTAssertEqual(results.first?.snippet, "The budget for the ⟦launch⟧ is approved.")
    }

    func testOneResultPerMeetingAndTheFirstHitPosition() throws {
        let results = try search.search("budget")
        XCTAssertEqual(Set(results.map(\.meetingID)), ["standup", "roadmap"])
        XCTAssertEqual(results.count, 2)
        XCTAssertEqual(results.first { $0.meetingID == "roadmap" }?.startMs, 30_000)
    }

    func testTitleHitComesFirst() throws {
        try transcripts.append(
            [TranscriptSegment(speaker: "You", startMs: 0, endMs: 1, text: "Back to the roadmap.")],
            meetingID: "standup"
        )
        let results = try search.search("roadmap")
        XCTAssertEqual(results.map(\.meetingID), ["roadmap", "standup"])
        XCTAssertEqual(results.first?.source, .title)
        XCTAssertEqual(results.first?.snippet, "⟦Roadmap⟧ planning")
        XCTAssertNil(results.first?.startMs)
    }

    func testNotesHit() throws {
        try meetings.update("standup") { $0.userNotes = "Ask Priya about the invoice" }
        let results = try search.search("invoice")
        XCTAssertEqual(results.map(\.meetingID), ["standup"])
        XCTAssertEqual(results.first?.source, .notes)
        XCTAssertEqual(results.first?.snippet, "Ask Priya about the ⟦invoice⟧")
    }

    func testPrefixMatching() throws {
        XCTAssertEqual(SearchService.ftsQuery("budg"), "\"budg\"*")
        XCTAssertEqual(try search.search("budg").count, 2)
        XCTAssertEqual(try search.search("week stand").map(\.meetingID), ["standup"])
        XCTAssertTrue(try search.search("budgets").isEmpty)
    }

    func testDiacriticsAndCaseAreIgnored() throws {
        XCTAssertEqual(try search.search("CAFE").map(\.meetingID), ["standup"])
        XCTAssertEqual(try search.search("café").map(\.meetingID), ["standup"])
    }

    func testPunctuationInTheQueryDoesNotThrow() throws {
        let queries = [
            "\"budget", "budget\"", "-budget", "budget -launch", "bud*get", "a:b", "(budget", "NEAR(", "'"
        ]
        for query in queries {
            XCTAssertNoThrow(try search.search(query), query)
        }
        XCTAssertEqual(try search.search("\"budget\"").count, 2)
        XCTAssertEqual(try search.search("-launch").map(\.meetingID), ["standup"])
        XCTAssertEqual(SearchService.ftsQuery("the \"big\" re-org"), "\"the\"* \"big\"* \"re\"* \"org\"*")
    }

    func testEmptyQueriesReturnNothing() throws {
        XCTAssertNil(SearchService.ftsQuery(""))
        XCTAssertNil(SearchService.ftsQuery("  -\" "))
        XCTAssertTrue(try search.search("   ").isEmpty)
        XCTAssertTrue(try search.search("zebra").isEmpty)
    }

    func testDeletedMeetingIsNoLongerFound() throws {
        try database.writer.write { db in
            _ = try Meeting.deleteOne(db, key: "standup")
        }
        XCTAssertTrue(try search.search("launch").isEmpty)
        XCTAssertTrue(try search.search("standup").isEmpty)
        XCTAssertEqual(try search.search("budget").map(\.meetingID), ["roadmap"])
    }

    func testReplacedTranscriptIsReindexed() throws {
        try transcripts.replaceAll(
            [TranscriptSegment(speaker: "You", startMs: 0, endMs: 1, text: "Only pricing now.")],
            meetingID: "standup"
        )
        XCTAssertTrue(try search.search("launch").isEmpty)
        XCTAssertEqual(try search.search("pricing").map(\.meetingID), ["standup"])
    }

    func testSearchIsFastWithAHundredMeetings() throws {
        for index in 0..<100 {
            let lines = (0..<200).map {
                ($0 * 9000, "Point \($0) about topic\(index % 10): follow up next week.")
            }
            try add("seed-\(index)", title: "Seeded meeting \(index)", lines: lines)
        }
        let start = Date()
        let results = try search.search("topic7")
        let elapsed = Date().timeIntervalSince(start)
        XCTAssertEqual(results.count, 10)
        XCTAssertLessThan(elapsed, 0.2)
    }

    func testMigrationIndexesRowsThatAlreadyExist() throws {
        let queue = try DatabaseQueue()
        var migrator = AppDatabase.migrator
        migrator.eraseDatabaseOnSchemaChange = false
        try migrator.migrate(queue, upTo: "v3")
        try queue.write { db in
            try Meeting(id: "old", title: "Quarterly review", startedAt: Date(), status: .ready).insert(db)
            try SegmentRecord(
                TranscriptSegment(speaker: "You", startMs: 5000, endMs: 6000, text: "Revenue doubled."),
                meetingID: "old"
            ).insert(db)
        }
        try migrator.migrate(queue)
        let service = SearchService(database: try AppDatabase(writer: queue))
        XCTAssertEqual(try service.search("revenue").map(\.meetingID), ["old"])
        XCTAssertEqual(try service.search("quarterly").map(\.meetingID), ["old"])
    }
}
