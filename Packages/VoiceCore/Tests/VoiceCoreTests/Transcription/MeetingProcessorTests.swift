import AVFoundation
import XCTest
@testable import VoiceCore

/// Returns samples whose value is the window's start in seconds, negated for the system track, so
/// the fake transcriber can tell which window it was given.
struct FakeTrackReader: AudioTrackReading {
    var durations: [String: Int] = [:]

    func durationMs(of url: URL) throws -> Int {
        guard let duration = durations[url.lastPathComponent] else {
            throw CocoaError(.fileNoSuchFile)
        }
        return duration
    }

    func samples(of url: URL, fromMs: Int, toMs: Int) throws -> [Float] {
        let sign: Float = url.lastPathComponent.hasPrefix("system") ? -1 : 1
        return [Float](repeating: sign * (Float(fromMs) / 1000 + 1), count: (toMs - fromMs) * 16)
    }
}

final class FakeTranscriber: Transcriber, @unchecked Sendable {
    struct Call: Equatable {
        let track: AudioTrack
        let fromMs: Int
        let sampleCount: Int
    }

    private let lock = NSLock()
    private var recorded: [Call] = []
    /// Throws this error on the given 1-based call number.
    var failure: (call: Int, error: Error)?
    var script: (Call) -> [RawSegment] = { call in
        [RawSegment(startMs: 100, endMs: 900, text: "\(call.track.rawValue) \(call.fromMs)")]
    }

    var calls: [Call] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    func transcribe(fileURL: URL, options: TranscriptionOptions) async throws -> [RawSegment] {
        []
    }

    func transcribe(samples: [Float], options: TranscriptionOptions) async throws -> [RawSegment] {
        let first = samples.first ?? 1
        let call = Call(
            track: first < 0 ? .system : .mic,
            fromMs: Int(((abs(first) - 1) * 1000).rounded()),
            sampleCount: samples.count
        )
        lock.lock()
        recorded.append(call)
        let number = recorded.count
        lock.unlock()
        if let failure, failure.call == number {
            throw failure.error
        }
        return script(call)
    }
}

struct FakeModelError: LocalizedError {
    var errorDescription: String? { "The model ran out of memory." }
}

final class MeetingProcessorTests: XCTestCase {
    private let paths = AppPaths(root: URL(fileURLWithPath: "/tmp/voice-processor-tests"))
    private var database: AppDatabase!
    private var meetings: MeetingStore!
    private var transcripts: TranscriptStore!
    private var transcriber = FakeTranscriber()

    override func setUpWithError() throws {
        database = try AppDatabase.inMemory()
        meetings = MeetingStore(database: database)
        transcripts = TranscriptStore(database: database)
        transcriber = FakeTranscriber()
    }

    private func makeProcessor(micMs: Int = 25_000, systemMs: Int = 12_000) -> MeetingProcessor {
        MeetingProcessor(
            paths: paths,
            database: database,
            transcriber: transcriber,
            reader: FakeTrackReader(durations: ["mic.caf": micMs, "system.caf": systemMs]),
            windowMs: 10_000
        )
    }

    private func seed(
        _ id: String = "m1",
        status: MeetingStatus = .transcribing,
        system: Bool = true,
        systemOffsetMs: Int = 0
    ) throws {
        try meetings.create(Meeting(
            id: id,
            title: "Test",
            startedAt: Date(timeIntervalSince1970: 1_700_000_000),
            micPath: "Recordings/\(id)/mic.caf",
            systemPath: system ? "Recordings/\(id)/system.caf" : nil,
            systemOffsetMs: systemOffsetMs,
            status: status
        ))
    }

    func testTranscribingMeetingBecomesReadyWithMergedSegments() async throws {
        try seed(systemOffsetMs: 500)
        let status = try await makeProcessor().process("m1")
        XCTAssertEqual(status, .ready)
        let meeting = try XCTUnwrap(try meetings.fetch("m1"))
        XCTAssertEqual(meeting.status, .ready)
        XCTAssertNil(meeting.errorMessage)
        XCTAssertEqual(meeting.micDoneMs, 25_000)
        XCTAssertEqual(meeting.systemDoneMs, 12_000)
        XCTAssertEqual(transcriber.calls, [
            .init(track: .mic, fromMs: 0, sampleCount: 160_000),
            .init(track: .mic, fromMs: 10_000, sampleCount: 160_000),
            .init(track: .mic, fromMs: 20_000, sampleCount: 80_000),
            .init(track: .system, fromMs: 0, sampleCount: 160_000),
            .init(track: .system, fromMs: 10_000, sampleCount: 32_000)
        ])
        let segments = try transcripts.segments(meetingID: "m1")
        XCTAssertEqual(segments.map(\.startMs), [100, 600, 10_100, 10_600, 20_100])
        XCTAssertEqual(segments.map(\.speaker), ["You", "Others", "You", "Others", "You"])
        XCTAssertEqual(segments[1].text, "system 0")
    }

    func testMicOnlyMeeting() async throws {
        try seed(system: false)
        let status = try await makeProcessor().process("m1")
        XCTAssertEqual(status, .ready)
        XCTAssertEqual(transcriber.calls.map(\.track), [.mic, .mic, .mic])
    }

    func testFilterAndEchoDedupeAreApplied() async throws {
        try seed()
        transcriber.script = { call in
            [
                RawSegment(startMs: 0, endMs: 3000, text: "the launch moves to next Friday"),
                RawSegment(startMs: 4000, endMs: 5000, text: "[BLANK_AUDIO]"),
                RawSegment(
                    startMs: 6000,
                    endMs: 7000,
                    text: call.track == .mic ? "Sounds good" : "Any questions"
                )
            ]
        }
        _ = try await makeProcessor(micMs: 10_000, systemMs: 10_000).process("m1")
        let segments = try transcripts.segments(meetingID: "m1")
        XCTAssertEqual(
            segments.map(\.text),
            ["the launch moves to next Friday", "Any questions", "Sounds good"]
        )
        XCTAssertEqual(segments.map(\.speaker), ["Others", "Others", "You"])
    }

    func testFailureStoresTheErrorMessage() async throws {
        try seed()
        transcriber.failure = (2, FakeModelError())
        let status = try await makeProcessor().process("m1")
        XCTAssertEqual(status, .failed)
        let meeting = try XCTUnwrap(try meetings.fetch("m1"))
        XCTAssertEqual(meeting.status, .failed)
        XCTAssertEqual(meeting.errorMessage, "The model ran out of memory.")
    }

    func testMissingAudioFileFails() async throws {
        try seed()
        let processor = MeetingProcessor(
            paths: paths,
            database: database,
            transcriber: transcriber,
            reader: FakeTrackReader()
        )
        let status = try await processor.process("m1")
        XCTAssertEqual(status, .failed)
        XCTAssertNotNil(try meetings.fetch("m1")?.errorMessage)
    }

    func testResumesAfterASimulatedCrashWithoutDuplicates() async throws {
        try seed()
        // The process dies during the fourth window (the first system window).
        transcriber.failure = (4, CancellationError())
        do {
            _ = try await makeProcessor().process("m1")
            XCTFail("the interrupted run should throw")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
        let interrupted = try XCTUnwrap(try meetings.fetch("m1"))
        XCTAssertEqual(interrupted.status, .transcribing)
        XCTAssertEqual(interrupted.micDoneMs, 25_000)
        XCTAssertEqual(interrupted.systemDoneMs, 0)
        XCTAssertEqual(try transcripts.segments(meetingID: "m1").count, 3)

        // A new processor, as after a relaunch, picks up where the stored progress says.
        transcriber = FakeTranscriber()
        await makeProcessor().resumePending()
        XCTAssertEqual(try meetings.fetch("m1")?.status, .ready)
        XCTAssertEqual(transcriber.calls.map(\.track), [.system, .system])
        XCTAssertEqual(transcriber.calls.map(\.fromMs), [0, 10_000])
        let texts = try transcripts.segments(meetingID: "m1").map(\.text)
        XCTAssertEqual(texts.count, 5)
        XCTAssertEqual(Set(texts).count, 5)
    }

    func testResumesInTheMiddleOfATrack() async throws {
        try seed(system: false)
        transcriber.failure = (2, CancellationError())
        _ = try? await makeProcessor().process("m1")
        XCTAssertEqual(try meetings.fetch("m1")?.micDoneMs, 10_000)
        transcriber = FakeTranscriber()
        _ = try await makeProcessor().process("m1")
        XCTAssertEqual(transcriber.calls.map(\.fromMs), [10_000, 20_000])
        XCTAssertEqual(try transcripts.segments(meetingID: "m1").map(\.startMs), [100, 10_100, 20_100])
    }

    func testRerunOnAReadyMeetingIsANoOp() async throws {
        try seed()
        let processor = makeProcessor()
        _ = try await processor.process("m1")
        let before = try transcripts.segments(meetingID: "m1")
        let callsBefore = transcriber.calls.count
        let status = try await processor.process("m1")
        XCTAssertEqual(status, .ready)
        XCTAssertEqual(transcriber.calls.count, callsBefore)
        XCTAssertEqual(try transcripts.segments(meetingID: "m1"), before)
    }

    func testOtherStatusesAreLeftAlone() async throws {
        try seed("rec", status: .recording)
        try seed("bad", status: .failed)
        let processor = makeProcessor()
        let recording = try await processor.process("rec")
        let failed = try await processor.process("bad")
        XCTAssertEqual(recording, .recording)
        XCTAssertEqual(failed, .failed)
        XCTAssertTrue(transcriber.calls.isEmpty)
    }

    func testUnknownMeetingThrows() async {
        do {
            _ = try await makeProcessor().process("nope")
            XCTFail("should throw")
        } catch {
            XCTAssertEqual(error as? MeetingStoreError, .notFound("nope"))
        }
    }

    func testResumePendingProcessesOnlyTranscribingMeetings() async throws {
        try seed("a")
        try seed("b", status: .ready)
        try seed("c")
        await makeProcessor(micMs: 5000, systemMs: 5000).resumePending()
        XCTAssertEqual(try meetings.fetch("a")?.status, .ready)
        XCTAssertEqual(try meetings.fetch("c")?.status, .ready)
        XCTAssertEqual(transcriber.calls.count, 4)
    }

    private func makeDiarizingProcessor(enabled: Bool, diarizer: FakeDiarizer) -> MeetingProcessor {
        MeetingProcessor(
            paths: paths,
            database: database,
            transcriber: transcriber,
            reader: FakeTrackReader(durations: ["mic.caf": 20_000, "system.caf": 20_000]),
            windowMs: 10_000,
            diarizer: diarizer,
            diarizationEnabled: { enabled }
        )
    }

    func testDiarizationIsOffByDefaultAndRelabelsOthersWhenOn() async throws {
        let diarizer = FakeDiarizer(spans: [
            DiarizationSpan(speakerID: "s1", startMs: 0, endMs: 10_000),
            DiarizationSpan(speakerID: "s2", startMs: 10_000, endMs: 20_000)
        ])
        try seed("off")
        _ = try await makeDiarizingProcessor(enabled: false, diarizer: diarizer).process("off")
        XCTAssertEqual(Set(try transcripts.segments(meetingID: "off").map(\.speaker)), ["You", "Others"])

        try seed("on")
        _ = try await makeDiarizingProcessor(enabled: true, diarizer: diarizer).process("on")
        let speakers = try transcripts.segments(meetingID: "on").map(\.speaker)
        XCTAssertEqual(speakers, ["Speaker 1", "You", "Speaker 2", "You"])
    }

    func testDiarizationFailureKeepsOthers() async throws {
        try seed()
        let processor = makeDiarizingProcessor(enabled: true, diarizer: FakeDiarizer(spans: nil))
        let status = try await processor.process("m1")
        XCTAssertEqual(status, .ready)
        XCTAssertEqual(Set(try transcripts.segments(meetingID: "m1").map(\.speaker)), ["You", "Others"])
    }

    func testLivePassTranscribesFullChunksAndStopLeavesOnlyTheTail() async throws {
        try seed(status: .recording)
        let processor = makeProcessor(micMs: 80_000, systemMs: 20_000)
        await processor.transcribeLive("m1")
        // The fake audio is flat, so each cut is the middle of the first whole window that starts
        // 25 s or more into the chunk: 25.1 s, then 50.3 s. The fake reader stamps one read with
        // its start, so both chunks of this single read report `fromMs` 0.
        XCTAssertEqual(transcriber.calls, [
            .init(track: .mic, fromMs: 0, sampleCount: 25_100 * 16),
            .init(track: .mic, fromMs: 0, sampleCount: 25_200 * 16)
        ])
        var meeting = try XCTUnwrap(try meetings.fetch("m1"))
        XCTAssertEqual(meeting.status, .recording)
        XCTAssertEqual(meeting.micDoneMs, 50_300)
        XCTAssertEqual(meeting.systemDoneMs, 0)

        await processor.transcribeLive("m1")
        XCTAssertEqual(transcriber.calls.count, 2, "less than 35 s of new audio waits")

        try meetings.updateStatus("m1", to: .transcribing)
        let status = try await processor.process("m1")
        XCTAssertEqual(status, .ready)
        XCTAssertEqual(Array(transcriber.calls.dropFirst(2)), [
            .init(track: .mic, fromMs: 50_300, sampleCount: 160_000),
            .init(track: .mic, fromMs: 60_300, sampleCount: 160_000),
            .init(track: .mic, fromMs: 70_300, sampleCount: 9_700 * 16),
            .init(track: .system, fromMs: 0, sampleCount: 160_000),
            .init(track: .system, fromMs: 10_000, sampleCount: 160_000)
        ])
        meeting = try XCTUnwrap(try meetings.fetch("m1"))
        XCTAssertEqual(meeting.micDoneMs, 80_000)
        let mic = try transcripts.segments(meetingID: "m1").filter { $0.speaker == "You" }
        XCTAssertEqual(mic.map(\.startMs), [100, 25_200, 50_400, 60_400, 70_400])
    }

    func testLivePassIgnoresMeetingsThatAreNotRecording() async throws {
        try seed(status: .transcribing)
        await makeProcessor(micMs: 80_000).transcribeLive("m1")
        XCTAssertTrue(transcriber.calls.isEmpty)
    }

    func testLivePassReadsACafThatIsStillBeingWritten() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("live-\(UUID().uuidString).caf")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try AudioFileWriter(url: url)
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16000))
        buffer.frameLength = 16000
        for _ in 0..<40 {
            writer.append(buffer)
        }
        XCTAssertEqual(writer.framesWritten, 640_000)
        let reader = AudioTrackReader()
        XCTAssertEqual(try reader.durationMs(of: url), 40_000)
        XCTAssertEqual(try reader.samples(of: url, fromMs: 30_000, toMs: 40_000).count, 160_000)
        writer.close()
    }
}

struct FakeDiarizer: Diarizer {
    /// `nil` makes `diarize` throw.
    var spans: [DiarizationSpan]?

    func diarize(samples: [Float]) async throws -> [DiarizationSpan] {
        guard let spans else {
            throw FakeModelError()
        }
        return spans
    }
}
