import AVFoundation
import XCTest
@testable import VoiceCore

final class AudioArchiverTests: XCTestCase {
    private var root = URL(fileURLWithPath: "/tmp")
    private var paths = AppPaths(root: URL(fileURLWithPath: "/tmp"))
    private var meetings: MeetingStore!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("voice-\(UUID().uuidString)")
        paths = AppPaths(root: root)
        meetings = MeetingStore(database: try AppDatabase.inMemory())
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
    }

    /// Copies a WAV fixture into a 16 kHz mono 16-bit CAF, the format recordings use.
    private func makeCAF(_ fixture: Fixture, at relativePath: String) throws -> URL {
        let url = paths.absolute(relativePath)
        _ = try paths.ensure(url.deletingLastPathComponent())
        let source = try AVAudioFile(forReading: fixture.url)
        let frames = AVAudioFrameCount(source.length)
        let format = source.processingFormat
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        try source.read(into: buffer)
        let writer = try AudioFileWriter(url: url)
        writer.append(buffer)
        writer.close()
        return url
    }

    private func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    func testConvertWritesAnAACFileOfTheSameDuration() throws {
        let caf = try makeCAF(.meetingA, at: "Recordings/m1/mic.caf")
        let m4a = try AudioArchiver.convert(caf)
        XCTAssertEqual(m4a.lastPathComponent, "mic.m4a")
        let original = try AudioArchiver.duration(of: caf)
        let archived = try AudioArchiver.duration(of: m4a)
        XCTAssertEqual(archived, original, accuracy: 0.5)
        XCTAssertGreaterThan(original, 5)
        let file = try AVAudioFile(forReading: m4a)
        XCTAssertEqual(file.fileFormat.streamDescription.pointee.mFormatID, kAudioFormatMPEG4AAC)
        XCTAssertEqual(file.fileFormat.channelCount, 1)
        XCTAssertTrue(exists(caf), "convert alone must not delete the CAF")
        let cafSize = try caf.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        let m4aSize = try m4a.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        XCTAssertLessThan(m4aSize, cafSize / 2)
    }

    func testArchiveUpdatesPathsThenRemovesTheCAFs() throws {
        let mic = try makeCAF(.meetingA, at: "Recordings/m1/mic.caf")
        let system = try makeCAF(.meetingB, at: "Recordings/m1/system.caf")
        try meetings.create(Meeting(
            id: "m1",
            title: "A",
            startedAt: Date(),
            micPath: "Recordings/m1/mic.caf",
            systemPath: "Recordings/m1/system.caf",
            status: .ready
        ))
        let archiver = AudioArchiver(paths: paths, meetings: meetings)
        XCTAssertEqual(try archiver.archive(meetingID: "m1"), [.mic, .system])
        let meeting = try XCTUnwrap(try meetings.fetch("m1"))
        XCTAssertEqual(meeting.micPath, "Recordings/m1/mic.m4a")
        XCTAssertEqual(meeting.systemPath, "Recordings/m1/system.m4a")
        XCTAssertFalse(exists(mic))
        XCTAssertFalse(exists(system))
        XCTAssertTrue(exists(paths.absolute("Recordings/m1/mic.m4a")))
        let systemM4A = paths.absolute("Recordings/m1/system.m4a")
        XCTAssertGreaterThan(try AudioTrackReader().durationMs(of: systemM4A), 5000)
        // A second run finds nothing left to convert.
        XCTAssertEqual(try archiver.archive(meetingID: "m1"), [])
    }

    func testFailedConversionKeepsTheCAFAndThePath() throws {
        let broken = paths.absolute("Recordings/m2/mic.caf")
        _ = try paths.ensure(broken.deletingLastPathComponent())
        try Data("not audio".utf8).write(to: broken)
        try meetings.create(Meeting(
            id: "m2", title: "B", startedAt: Date(), micPath: "Recordings/m2/mic.caf", status: .ready
        ))
        let archiver = AudioArchiver(paths: paths, meetings: meetings)
        XCTAssertEqual(try archiver.archive(meetingID: "m2"), [])
        XCTAssertTrue(exists(broken))
        XCTAssertEqual(try meetings.fetch("m2")?.micPath, "Recordings/m2/mic.caf")
        XCTAssertFalse(exists(paths.absolute("Recordings/m2/mic.m4a")))
    }

    func testDurationMismatchIsRejected() throws {
        let long = try makeCAF(.silence10s, at: "Recordings/m3/long.caf")
        let short = try makeCAF(.hello, at: "Recordings/m3/short.caf")
        XCTAssertThrowsError(try AudioArchiver.verify(source: long, archived: short)) { error in
            guard case AudioArchiverError.durationMismatch = error else {
                return XCTFail("unexpected error \(error)")
            }
        }
        XCTAssertNoThrow(try AudioArchiver.verify(source: long, archived: long))
    }
}
