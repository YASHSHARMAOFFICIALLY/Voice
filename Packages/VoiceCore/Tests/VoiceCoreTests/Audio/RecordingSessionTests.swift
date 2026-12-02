import AVFoundation
import XCTest
@testable import VoiceCore

final class FakeCaptureSource: AudioCaptureSource, @unchecked Sendable {
    var firstSampleHostTimeNs: UInt64?
    var hostTimeOnStart: UInt64?
    var startError: Error?
    var started = false
    var stopped = false

    init(hostTimeNs: UInt64?) {
        self.hostTimeOnStart = hostTimeNs
    }

    func start(sink: AudioBufferSink) async throws {
        if let startError {
            throw startError
        }
        started = true
        firstSampleHostTimeNs = hostTimeOnStart
        sink.append(AudioTestSupport.sine(seconds: 0.5, sampleRate: 48000, channelGains: [0.5]))
    }

    func stop() async {
        stopped = true
    }
}

final class RecordingSessionTests: XCTestCase {
    private var root = URL(fileURLWithPath: "/tmp")
    private var paths = AppPaths(root: URL(fileURLWithPath: "/tmp"))
    private var store: MeetingStore!
    private let startDate = Date(timeIntervalSince1970: 1_700_000_000)

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("voice-\(UUID().uuidString)")
        paths = AppPaths(root: root)
        store = MeetingStore(database: try AppDatabase.inMemory())
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
    }

    private func makeSession(
        mic: FakeCaptureSource,
        system: FakeCaptureSource?,
        granted: Bool
    ) -> RecordingSession {
        RecordingSession(
            paths: paths,
            store: store,
            mic: mic,
            system: system,
            screenRecordingGranted: { granted },
            now: { [startDate] in startDate }
        )
    }

    func testOffsetsAreRelativeToTheEarlierTrack() {
        let micFirst = RecordingSession.offsets(micHostTimeNs: 1_000_000_000, systemHostTimeNs: 1_250_000_000)
        XCTAssertEqual(micFirst.micMs, 0)
        XCTAssertEqual(micFirst.systemMs, 250)
        let systemFirst = RecordingSession.offsets(
            micHostTimeNs: 5_040_000_000, systemHostTimeNs: 5_000_000_000
        )
        XCTAssertEqual(systemFirst.micMs, 40)
        XCTAssertEqual(systemFirst.systemMs, 0)
        let micOnly = RecordingSession.offsets(micHostTimeNs: 9_000_000_000, systemHostTimeNs: nil)
        XCTAssertEqual(micOnly.micMs, 0)
        XCTAssertEqual(micOnly.systemMs, 0)
    }

    func testStartAndStopStoreBothTracksAndOffsets() async throws {
        let mic = FakeCaptureSource(hostTimeNs: 2_000_000_000)
        let system = FakeCaptureSource(hostTimeNs: 2_120_000_000)
        let session = makeSession(mic: mic, system: system, granted: true)

        let started = try await session.start(meetingID: "m1", title: "Standup", sourceApp: "us.zoom.xos")
        XCTAssertTrue(session.hasSystemTrack)
        XCTAssertEqual(session.levels.mic, 0.3535, accuracy: 0.01)
        XCTAssertEqual(session.levels.system, 0.3535, accuracy: 0.01)
        XCTAssertEqual(started.status, .recording)
        XCTAssertEqual(started.micPath, "Recordings/m1/mic.caf")
        XCTAssertEqual(started.systemPath, "Recordings/m1/system.caf")
        XCTAssertEqual(try store.fetch("m1")?.sourceApp, "us.zoom.xos")
        XCTAssertTrue(session.isRecording)

        let stopped = try await session.stop()
        XCTAssertEqual(stopped.micOffsetMs, 0)
        XCTAssertEqual(stopped.systemOffsetMs, 120)
        XCTAssertEqual(stopped.endedAt, startDate)
        XCTAssertTrue(mic.stopped)
        XCTAssertTrue(system.stopped)
        XCTAssertFalse(session.isRecording)

        let micFile = try AVAudioFile(forReading: paths.absolute("Recordings/m1/mic.caf"))
        XCTAssertEqual(Double(micFile.length), 8000, accuracy: 160)
        let systemFile = try AVAudioFile(forReading: paths.absolute("Recordings/m1/system.caf"))
        XCTAssertEqual(Double(systemFile.length), 8000, accuracy: 160)
    }

    func testMicOnlyWhenScreenRecordingIsNotGranted() async throws {
        let mic = FakeCaptureSource(hostTimeNs: 2_000_000_000)
        let system = FakeCaptureSource(hostTimeNs: 1_000_000_000)
        let session = makeSession(mic: mic, system: system, granted: false)

        let started = try await session.start(meetingID: "m2", title: "Mic only")
        XCTAssertNil(started.systemPath)
        XCTAssertFalse(system.started)
        let stopped = try await session.stop()
        XCTAssertNil(stopped.systemPath)
        XCTAssertEqual(stopped.micOffsetMs, 0)
        XCTAssertEqual(stopped.systemOffsetMs, 0)
        XCTAssertFalse(system.stopped)
        let systemURL = paths.absolute("Recordings/m2/system.caf")
        XCTAssertFalse(FileManager.default.fileExists(atPath: systemURL.path))
    }

    func testMicOnlyWhenSystemCaptureFailsToStart() async throws {
        let mic = FakeCaptureSource(hostTimeNs: 2_000_000_000)
        let system = FakeCaptureSource(hostTimeNs: 1_000_000_000)
        system.startError = SystemAudioCaptureError.noDisplay
        let session = makeSession(mic: mic, system: system, granted: true)
        let started = try await session.start(meetingID: "m3", title: "Fallback")
        XCTAssertNil(started.systemPath)
        _ = try await session.stop()
        XCTAssertNil(try store.fetch("m3")?.systemPath)
    }

    func testStartTwiceAndStopWithoutStartThrow() async throws {
        let session = makeSession(mic: FakeCaptureSource(hostTimeNs: 1), system: nil, granted: true)
        do {
            _ = try await session.stop()
            XCTFail("stop without start should throw")
        } catch {
            XCTAssertEqual(error as? RecordingSessionError, .notRecording)
        }
        try await session.start(meetingID: "m4", title: "A")
        do {
            try await session.start(meetingID: "m5", title: "B")
            XCTFail("second start should throw")
        } catch {
            XCTAssertEqual(error as? RecordingSessionError, .alreadyRecording)
        }
    }
}
