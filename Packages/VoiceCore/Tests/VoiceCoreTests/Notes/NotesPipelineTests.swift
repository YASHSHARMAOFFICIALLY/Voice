import GRDB
import XCTest
@testable import VoiceCore

final class NotesPipelineTests: XCTestCase {
    private let paths = AppPaths(root: URL(fileURLWithPath: "/tmp/voice-notes-pipeline-tests"))
    private var database: AppDatabase!
    private var meetings: MeetingStore!
    private var transcripts: TranscriptStore!
    private var notes: NotesStore!

    private let notesJSON = """
        {"title": "Budget review", "summary": ["Over budget"], "decisions": ["Cut travel"],
         "actionItems": [{"text": "Send the sheet", "owner": "Priya"}, {"text": "Book the room"}]}
        """

    override func setUpWithError() throws {
        database = try AppDatabase.inMemory()
        meetings = MeetingStore(database: database)
        transcripts = TranscriptStore(database: database)
        notes = NotesStore(database: database)
    }

    private func makeProcessor(llm: LLMClient?, provider: String = "local") -> MeetingProcessor {
        MeetingProcessor(
            paths: paths,
            database: database,
            transcriber: FakeTranscriber(),
            reader: FakeTrackReader(durations: ["mic.caf": 25_000, "system.caf": 12_000]),
            windowMs: 10_000,
            notesLLM: {
                llm.map { NotesLLM(client: $0, provider: provider, maxChunkTokens: 2500) }
            }
        )
    }

    private func seed(status: MeetingStatus = .transcribing, userNotes: String = "") throws {
        try meetings.create(Meeting(
            id: "m1",
            title: "Test",
            startedAt: Date(timeIntervalSince1970: 1_700_000_000),
            micPath: "Recordings/m1/mic.caf",
            systemPath: "Recordings/m1/system.caf",
            status: status,
            userNotes: userNotes
        ))
    }

    private func actionItemCount() throws -> Int {
        try database.writer.read { db in
            try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM actionItems") ?? 0
        }
    }

    func testFullPipelineStoresNotesActionItemsAndProvider() async throws {
        try seed(userNotes: "ask about travel")
        let client = FakeLLMClient([notesJSON, "ask about travel\n- Travel is cut"])
        let status = try await makeProcessor(llm: client).process("m1")
        XCTAssertEqual(status, .ready)

        let meeting = try XCTUnwrap(try meetings.fetch("m1"))
        XCTAssertEqual(meeting.status, .ready)
        XCTAssertNil(meeting.errorMessage)
        XCTAssertTrue(meeting.hasNotes)
        XCTAssertEqual(meeting.enhancedNotes, "ask about travel\n- Travel is cut")
        XCTAssertEqual(meeting.llmProvider, "local")
        let stored = try XCTUnwrap(try notes.notes(meetingID: "m1"))
        XCTAssertEqual(stored.title, "Budget review")
        XCTAssertEqual(stored.decisions, ["Cut travel"])
        let items = try notes.actionItems(meetingID: "m1")
        XCTAssertEqual(items.map(\.text), ["Send the sheet", "Book the room"])
        XCTAssertEqual(items.map(\.owner), ["Priya", nil])
        XCTAssertEqual(items.map(\.done), [false, false])
        XCTAssertFalse(try transcripts.segments(meetingID: "m1").isEmpty)
        // One call for the notes, one to enhance the user's notes.
        XCTAssertEqual(client.requests.count, 2)
        XCTAssertTrue(client.requests[0].user.contains("] You: "))
    }

    func testEmptyUserNotesStoreNoEnhancedNotes() async throws {
        try seed()
        let client = FakeLLMClient([notesJSON])
        _ = try await makeProcessor(llm: client).process("m1")
        let meeting = try XCTUnwrap(try meetings.fetch("m1"))
        XCTAssertTrue(meeting.hasNotes)
        XCTAssertNil(meeting.enhancedNotes)
        XCTAssertEqual(client.requests.count, 1)
    }

    func testNoLLMGoesToReadyWithATranscriptOnly() async throws {
        try seed()
        let status = try await makeProcessor(llm: nil).process("m1")
        XCTAssertEqual(status, .ready)
        let meeting = try XCTUnwrap(try meetings.fetch("m1"))
        XCTAssertEqual(meeting.status, .ready)
        XCTAssertFalse(meeting.hasNotes)
        XCTAssertNil(meeting.llmProvider)
        XCTAssertNil(meeting.errorMessage)
        XCTAssertFalse(try transcripts.segments(meetingID: "m1").isEmpty)
        XCTAssertEqual(try actionItemCount(), 0)
    }

    func testRegenerationReplacesActionItemsAndKeepsDoneFlags() async throws {
        try seed()
        let regenerated = """
            {"title": "Budget review v2",
             "actionItems": [{"text": "Send the sheet"}, {"text": "Email finance"}]}
            """
        let client = FakeLLMClient([notesJSON, regenerated, regenerated])
        let processor = makeProcessor(llm: client)
        _ = try await processor.process("m1")
        let first = try notes.actionItems(meetingID: "m1")
        try notes.setDone(true, actionItemID: try XCTUnwrap(first.first?.id))
        let segmentsBefore = try transcripts.segments(meetingID: "m1")

        let status = try await processor.regenerateNotes("m1")
        XCTAssertEqual(status, .ready)
        _ = try await processor.regenerateNotes("m1")

        let items = try notes.actionItems(meetingID: "m1")
        XCTAssertEqual(items.map(\.text), ["Send the sheet", "Email finance"])
        XCTAssertEqual(items.map(\.done), [true, false])
        XCTAssertEqual(try actionItemCount(), 2)
        XCTAssertEqual(try notes.notes(meetingID: "m1")?.title, "Budget review v2")
        XCTAssertEqual(try meetings.fetch("m1")?.status, .ready)
        // Only the notes stage reran: the transcript is untouched.
        XCTAssertEqual(try transcripts.segments(meetingID: "m1"), segmentsBefore)
        XCTAssertEqual(client.requests.count, 3)
    }

    func testRegenerateWithoutAnLLMKeepsTheOldNotes() async throws {
        try seed()
        _ = try await makeProcessor(llm: FakeLLMClient([notesJSON])).process("m1")
        let status = try await makeProcessor(llm: nil).regenerateNotes("m1")
        XCTAssertEqual(status, .ready)
        XCTAssertEqual(try notes.notes(meetingID: "m1")?.title, "Budget review")
        XCTAssertEqual(try actionItemCount(), 2)
    }

    func testRegenerateLeavesUnfinishedMeetingsAlone() async throws {
        try seed(status: .recording)
        let client = FakeLLMClient([notesJSON])
        let status = try await makeProcessor(llm: client).regenerateNotes("m1")
        XCTAssertEqual(status, .recording)
        XCTAssertTrue(client.requests.isEmpty)
    }

    func testLLMFailureStillEndsReadyWithTheTranscript() async throws {
        try seed()
        let client = FakeLLMClient(results: [.failure(LLMError.rateLimited)])
        let status = try await makeProcessor(llm: client).process("m1")
        XCTAssertEqual(status, .ready)
        let meeting = try XCTUnwrap(try meetings.fetch("m1"))
        XCTAssertFalse(meeting.hasNotes)
        XCTAssertTrue(try XCTUnwrap(meeting.errorMessage).hasPrefix(MeetingProcessor.notesFailedPrefix))
        XCTAssertFalse(try transcripts.segments(meetingID: "m1").isEmpty)
    }

    func testResumePendingFinishesAMeetingLeftInSummarizing() async throws {
        try seed(status: .summarizing)
        try transcripts.append(
            [TranscriptSegment(speaker: "You", startMs: 0, endMs: 2000, text: "We are over budget.")],
            meetingID: "m1"
        )
        let client = FakeLLMClient([notesJSON])
        await makeProcessor(llm: client).resumePending()
        let meeting = try XCTUnwrap(try meetings.fetch("m1"))
        XCTAssertEqual(meeting.status, .ready)
        XCTAssertTrue(meeting.hasNotes)
        XCTAssertEqual(client.requests.count, 1)
    }

    func testDeletingAMeetingDeletesItsActionItems() async throws {
        try seed()
        _ = try await makeProcessor(llm: FakeLLMClient([notesJSON])).process("m1")
        try await database.writer.write { db in
            try db.execute(sql: "DELETE FROM meetings WHERE id = 'm1'")
        }
        XCTAssertEqual(try actionItemCount(), 0)
    }

    func testV3MigrationKeepsExistingRows() throws {
        let queue = try DatabaseQueue()
        var migrator = AppDatabase.migrator
        migrator.eraseDatabaseOnSchemaChange = false
        try migrator.migrate(queue, upTo: "v2")
        try queue.write { db in
            try db.execute(
                sql: """
                    INSERT INTO meetings (id, title, startedAt, status, createdAt)
                    VALUES ('old', 'Old', '2026-01-01', 'ready', '2026-01-01')
                    """
            )
        }
        try migrator.migrate(queue)
        let old = try XCTUnwrap(try MeetingStore(database: AppDatabase(writer: queue)).fetch("old"))
        XCTAssertEqual(old.title, "Old")
        XCTAssertFalse(old.hasNotes)
        XCTAssertNil(old.llmProvider)
    }
}
