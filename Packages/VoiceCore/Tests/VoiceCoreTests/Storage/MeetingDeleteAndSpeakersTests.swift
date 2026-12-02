import GRDB
import XCTest
@testable import VoiceCore

final class MeetingDeleteAndSpeakersTests: XCTestCase {
    private var root: URL!
    private var paths: AppPaths!
    private var database: AppDatabase!
    private var store: MeetingStore!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("voice-\(UUID().uuidString)")
        paths = AppPaths(root: root)
        database = try AppDatabase.inMemory()
        store = MeetingStore(database: database)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func addMeeting(_ id: String, withFolder: Bool = true) throws {
        try store.create(Meeting(id: id, title: "Call \(id)", startedAt: Date(), status: .ready))
        try TranscriptStore(database: database).append(
            [
                TranscriptSegment(speaker: "Others", startMs: 0, endMs: 1, text: "Hello from pricing.")
            ],
            meetingID: id
        )
        try NotesStore(database: database).save(
            MeetingNotes(title: "Call", actionItems: [.init(text: "Send the deck")]),
            enhancedNotes: nil,
            provider: "local",
            meetingID: id
        )
        if withFolder {
            let folder = try paths.ensure(paths.recordingsDir(id))
            try Data([1, 2, 3]).write(to: folder.appendingPathComponent("mic.caf"))
        }
    }

    private func count(_ table: String) throws -> Int {
        try database.writer.read { db in
            try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM \(table)") ?? 0
        }
    }

    func testSpeakerNamesAreStoredPerMeetingAndAppearInTheExport() throws {
        try addMeeting("a")
        try addMeeting("b")
        try store.setSpeakerName("  Priya ", for: "Others", meetingID: "a")
        XCTAssertEqual(try store.speakerNames(meetingID: "a"), ["Others": "Priya"])
        XCTAssertEqual(try store.speakerNames(meetingID: "b"), [:])

        let meeting = try XCTUnwrap(store.fetch("a"))
        let output = MarkdownExporter.export(
            meeting: meeting,
            notes: nil,
            segments: try TranscriptStore(database: database).segments(meetingID: "a"),
            speakerNames: try store.speakerNames(meetingID: "a"),
            includeTranscript: true
        )
        XCTAssertTrue(output.contains("[00:00] Priya: Hello from pricing."))
        XCTAssertFalse(output.contains("Others:"))
    }

    func testRenamingAgainReplacesAndAnEmptyNameRestoresTheLabel() throws {
        try addMeeting("a")
        try store.setSpeakerName("Priya", for: "Others", meetingID: "a")
        try store.setSpeakerName("Priya S.", for: "Others", meetingID: "a")
        XCTAssertEqual(try store.speakerNames(meetingID: "a"), ["Others": "Priya S."])
        XCTAssertEqual(try count("speakerNames"), 1)
        try store.setSpeakerName(" ", for: "Others", meetingID: "a")
        XCTAssertEqual(try store.speakerNames(meetingID: "a"), [:])
        try store.setSpeakerName("Others", for: "Others", meetingID: "a")
        XCTAssertEqual(try count("speakerNames"), 0)
    }

    func testDeleteRemovesTheRowsAndTheFolder() throws {
        try addMeeting("a")
        try addMeeting("b")
        try store.setSpeakerName("Priya", for: "Others", meetingID: "a")
        try store.delete("a", paths: paths)

        XCTAssertNil(try store.fetch("a"))
        XCTAssertEqual(try count("segments"), 1)
        XCTAssertEqual(try count("actionItems"), 1)
        XCTAssertEqual(try count("speakerNames"), 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.recordingsDir("a").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: paths.recordingsDir("b").path))
        XCTAssertTrue(try SearchService(database: database).search("pricing").map(\.meetingID) == ["b"])
    }

    func testDeleteWorksWithoutARecordingFolder() throws {
        try addMeeting("a", withFolder: false)
        XCTAssertNoThrow(try store.delete("a", paths: paths))
        XCTAssertNil(try store.fetch("a"))
    }

    func testFilesAreKeptWhenTheDatabaseDeleteFails() throws {
        try addMeeting("a")
        XCTAssertThrowsError(try store.delete("missing", paths: paths))
        // A trigger that makes the delete fail stands in for any database error.
        try database.writer.write { db in
            try db.execute(sql: """
                CREATE TRIGGER blockDelete BEFORE DELETE ON meetings
                BEGIN SELECT RAISE(ABORT, 'blocked'); END
                """)
        }
        XCTAssertThrowsError(try store.delete("a", paths: paths))
        XCTAssertNotNil(try store.fetch("a"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: paths.recordingsDir("a").path))
        XCTAssertEqual(try count("segments"), 1)
    }
}
