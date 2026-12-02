import XCTest
@testable import VoiceCore

final class RetentionPolicyTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func meeting(
        _ id: String,
        daysAgo: Double,
        status: MeetingStatus = .ready,
        hasAudio: Bool = true,
        ended: Bool = true
    ) -> Meeting {
        let end = now.addingTimeInterval(-daysAgo * 86_400)
        return Meeting(
            id: id,
            title: id,
            startedAt: end.addingTimeInterval(-1800),
            endedAt: ended ? end : nil,
            micPath: hasAudio ? "Recordings/\(id)/mic.m4a" : nil,
            systemPath: hasAudio ? "Recordings/\(id)/system.m4a" : nil,
            status: status
        )
    }

    func testSelectsFinishedMeetingsOlderThanTheLimit() {
        let meetings = [
            meeting("old", daysAgo: 31),
            meeting("just-over", daysAgo: 30.01),
            meeting("just-under", daysAgo: 29.99),
            meeting("new", daysAgo: 1),
            meeting("old-no-audio", daysAgo: 90, hasAudio: false),
            meeting("old-failed", daysAgo: 90, status: .failed),
            meeting("old-transcribing", daysAgo: 90, status: .transcribing),
            meeting("old-interrupted", daysAgo: 90, status: .interrupted),
            meeting("old-no-end", daysAgo: 90, ended: false)
        ]
        let expired = RetentionPolicy(days: 30).expired(meetings, now: now)
        XCTAssertEqual(expired.map(\.id), ["old", "just-over", "old-no-end"])
    }

    func testNeverIsTheDefault() throws {
        let meetings = [meeting("ancient", daysAgo: 5000)]
        XCTAssertEqual(RetentionPolicy(days: 0).expired(meetings, now: now), [])
        XCTAssertEqual(RetentionPolicy(days: -5).days, 0)

        let name = "voice.test.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertEqual(RetentionPolicy.load(defaults), RetentionPolicy(days: 0))
        defaults.set(7, forKey: SettingsKeys.audioRetentionDays)
        XCTAssertEqual(RetentionPolicy.load(defaults), RetentionPolicy(days: 7))
    }

    func testApplyDeletesAudioAndKeepsTheMeetingAndTranscript() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("voice-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = AppPaths(root: root)
        let database = try AppDatabase.inMemory()
        let store = MeetingStore(database: database)
        let transcripts = TranscriptStore(database: database)
        for item in [meeting("old", daysAgo: 40), meeting("new", daysAgo: 2)] {
            try store.create(item)
            let folder = try paths.ensure(paths.recordingsDir(item.id))
            try Data(count: 100).write(to: folder.appendingPathComponent("mic.m4a"))
            try transcripts.append(
                [TranscriptSegment(speaker: "You", startMs: 0, endMs: 1000, text: "Hello")],
                meetingID: item.id
            )
        }

        let removed = try RetentionPolicy(days: 30).apply(store: store, paths: paths, now: now)

        XCTAssertEqual(removed, ["old"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.recordingsDir("old").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: paths.recordingsDir("new").path))
        let old = try XCTUnwrap(try store.fetch("old"))
        XCTAssertNil(old.micPath)
        XCTAssertNil(old.systemPath)
        XCTAssertEqual(old.status, .ready)
        XCTAssertEqual(try transcripts.segments(meetingID: "old").map(\.text), ["Hello"])
        XCTAssertNotNil(try store.fetch("new")?.micPath)
        // A second run has nothing left to do.
        XCTAssertEqual(try RetentionPolicy(days: 30).apply(store: store, paths: paths, now: now), [])
    }
}
