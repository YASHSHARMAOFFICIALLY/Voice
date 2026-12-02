import AVFoundation
import XCTest
@testable import VoiceCore

final class CrashRecoveryTests: XCTestCase {
    private var paths: AppPaths!
    private var database: AppDatabase!
    private var store: MeetingStore!
    private let start = Date(timeIntervalSince1970: 1_700_000_000)

    override func setUpWithError() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("voice-recovery-\(UUID().uuidString)")
        paths = AppPaths(root: root)
        database = try AppDatabase.inMemory()
        store = MeetingStore(database: database)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: paths.root)
    }

    /// Writes `seconds` of audio and returns the writer still open, as a killed app leaves it.
    private func writeUnclosedMic(_ id: String, seconds: Int) throws -> AudioFileWriter {
        let folder = try paths.ensure(paths.recordingsDir(id))
        let writer = try AudioFileWriter(url: folder.appendingPathComponent(RecordingSession.micFileName))
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16000))
        buffer.frameLength = 16000
        for _ in 0..<seconds {
            writer.append(buffer)
        }
        _ = writer.framesWritten
        return writer
    }

    func testRecordingRowWithCafMovesToTranscribingAndIsProcessed() async throws {
        let writer = try writeUnclosedMic("m1", seconds: 12)
        try store.create(Meeting(
            id: "m1",
            title: "Cut off",
            startedAt: start,
            micPath: "Recordings/m1/mic.caf",
            systemPath: "Recordings/m1/system.caf",
            status: .recording
        ))
        try store.create(Meeting(id: "done", title: "Old", startedAt: start, status: .ready))

        XCTAssertEqual(try store.recoverInterrupted(paths: paths), ["m1"])
        let meeting = try XCTUnwrap(try store.fetch("m1"))
        XCTAssertEqual(meeting.status, .transcribing)
        XCTAssertEqual(meeting.endedAt, start.addingTimeInterval(12))
        XCTAssertEqual(meeting.micPath, "Recordings/m1/mic.caf")
        XCTAssertNil(meeting.systemPath, "the system track was never written")
        XCTAssertEqual(try store.fetch("done")?.status, .ready)

        let transcriber = FakeTranscriber()
        let processor = MeetingProcessor(paths: paths, database: database, transcriber: transcriber)
        await processor.resumePending()
        XCTAssertEqual(try store.fetch("m1")?.status, .ready)
        XCTAssertEqual(transcriber.calls.map(\.sampleCount), [12 * 16000])
        XCTAssertEqual(try TranscriptStore(database: database).segments(meetingID: "m1").count, 1)
        writer.close()
    }

    func testRecordingWithoutAudioFails() throws {
        try store.create(Meeting(
            id: "m1", title: "Empty", startedAt: start, micPath: "Recordings/m1/mic.caf", status: .recording
        ))
        XCTAssertEqual(try store.recoverInterrupted(paths: paths), [])
        let meeting = try XCTUnwrap(try store.fetch("m1"))
        XCTAssertEqual(meeting.status, .failed)
        XCTAssertNotNil(meeting.errorMessage)
    }

    func testRowsLeftInterruptedByAnEarlierLaunchAreRecoveredToo() throws {
        let writer = try writeUnclosedMic("m1", seconds: 3)
        try store.create(Meeting(
            id: "m1", title: "Twice", startedAt: start, micPath: "Recordings/m1/mic.caf", status: .interrupted
        ))
        XCTAssertEqual(try store.recoverInterrupted(paths: paths), ["m1"])
        XCTAssertEqual(try store.recoverInterrupted(paths: paths), [])
        XCTAssertEqual(try store.fetch("m1")?.status, .transcribing)
        writer.close()
    }
}
