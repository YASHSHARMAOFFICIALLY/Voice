import AVFoundation
import XCTest
@testable import VoiceCore

final class StorageJobTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private var root = URL(fileURLWithPath: "/tmp")
    private var paths = AppPaths(root: URL(fileURLWithPath: "/tmp"))
    private var database: AppDatabase!
    private var meetings: MeetingStore!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("voice-\(UUID().uuidString)")
        paths = AppPaths(root: root)
        database = try AppDatabase.inMemory()
        meetings = MeetingStore(database: database)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
    }

    private func exists(_ relativePath: String) -> Bool {
        FileManager.default.fileExists(atPath: paths.absolute(relativePath).path)
    }

    /// A meeting with a real 16 kHz CAF mic track.
    private func addMeeting(_ id: String, status: MeetingStatus, daysAgo: Double) throws {
        let path = "Recordings/\(id)/mic.caf"
        let url = paths.absolute(path)
        _ = try paths.ensure(url.deletingLastPathComponent())
        let source = try AVAudioFile(forReading: Fixture.meetingA.url)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(
            pcmFormat: source.processingFormat,
            frameCapacity: AVAudioFrameCount(source.length)
        ))
        try source.read(into: buffer)
        let writer = try AudioFileWriter(url: url)
        writer.append(buffer)
        writer.close()
        let end = now.addingTimeInterval(-daysAgo * 86_400)
        try meetings.create(Meeting(
            id: id,
            title: id,
            startedAt: end.addingTimeInterval(-60),
            endedAt: end,
            micPath: path,
            status: status
        ))
    }

    func testArchivesReadyMeetingsAndReportsBytesFreed() throws {
        try addMeeting("ready", status: .ready, daysAgo: 1)
        try addMeeting("busy", status: .transcribing, daysAgo: 1)
        let before = DiskUsage.bytes(at: paths.recordingsRoot)

        let job = StorageJob(paths: paths, store: meetings)
        let result = try job.run(policy: RetentionPolicy(days: 0), now: now)

        XCTAssertEqual(result.archivedMeetings, 1)
        XCTAssertEqual(result.expiredMeetings, 0)
        XCTAssertEqual(try meetings.fetch("ready")?.micPath, "Recordings/ready/mic.m4a")
        XCTAssertTrue(exists("Recordings/ready/mic.m4a"))
        XCTAssertFalse(exists("Recordings/ready/mic.caf"))
        // Still being transcribed: its CAF is untouched.
        XCTAssertEqual(try meetings.fetch("busy")?.micPath, "Recordings/busy/mic.caf")
        XCTAssertTrue(exists("Recordings/busy/mic.caf"))
        XCTAssertGreaterThan(result.bytesFreed, 0)
        XCTAssertEqual(result.bytesFreed, before - DiskUsage.bytes(at: paths.recordingsRoot))
    }

    func testExpiredAudioIsDeletedAndTheTranscriptStays() throws {
        try addMeeting("old", status: .ready, daysAgo: 40)
        try addMeeting("new", status: .ready, daysAgo: 2)
        let transcripts = TranscriptStore(database: database)
        let segment = TranscriptSegment(speaker: TranscriptSegment.you, startMs: 0, endMs: 900, text: "kept")
        try transcripts.append([segment], meetingID: "old", track: .mic, doneMs: 900)

        let job = StorageJob(paths: paths, store: meetings)
        let result = try job.run(policy: RetentionPolicy(days: 30), now: now)

        XCTAssertEqual(result.archivedMeetings, 2)
        XCTAssertEqual(result.expiredMeetings, 1)
        XCTAssertNil(try meetings.fetch("old")?.micPath)
        XCTAssertFalse(exists("Recordings/old/mic.m4a"))
        XCTAssertFalse(exists("Recordings/old/mic.caf"))
        XCTAssertEqual(try transcripts.segments(meetingID: "old").map(\.text), ["kept"])
        XCTAssertTrue(exists("Recordings/new/mic.m4a"))
    }

    func testASecondRunFreesNothing() throws {
        try addMeeting("ready", status: .ready, daysAgo: 1)
        let job = StorageJob(paths: paths, store: meetings)
        _ = try job.run(policy: RetentionPolicy(days: 0), now: now)
        XCTAssertEqual(try job.run(policy: RetentionPolicy(days: 0), now: now), StorageJob.Result())
    }

    func testRunsEvery24Hours() {
        XCTAssertEqual(StorageJob.interval, 86_400)
    }
}
