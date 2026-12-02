import XCTest
@testable import VoiceCore

/// M9.4: a synthetic two-hour meeting through the real pipeline. Skipped unless
/// `VOICE_INTEGRATION=1`. `VOICE_LONG_MODEL` picks the model (default `small`; use `turbo` for the
/// memory check) and `VOICE_LONG_HOURS` the length (default 2).
final class LongMeetingIntegrationTests: XCTestCase {
    private static let periodMs = 20_000
    private static let systemDelayMs = 10_000

    private let environment = ProcessInfo.processInfo.environment
    private var cache: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("VoiceIntegrationTests", isDirectory: true)
    }

    private func makeFixture(hours: Double) throws -> URL {
        let folder = cache.appendingPathComponent("long-\(hours)h", isDirectory: true)
        let files = FileManager.default
        if files.fileExists(atPath: folder.appendingPathComponent("system.caf").path) {
            return folder
        }
        let script = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("scripts/make-long-fixture.swift")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["swift", script.path, folder.path, String(hours)]
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, "make-long-fixture.swift failed")
        return folder
    }

    /// The share of spoken clips that at least one of `segments` overlaps.
    private func coverage(
        _ segments: [TranscriptSegment],
        firstMs: Int,
        clipMs: Int,
        totalMs: Int
    ) -> Double {
        var clips = 0
        var covered = 0
        var start = firstMs
        while start + Self.periodMs <= totalMs {
            clips += 1
            let end = start + clipMs
            if segments.contains(where: { $0.startMs < end && $0.endMs > start }) {
                covered += 1
            }
            start += Self.periodMs
        }
        return clips == 0 ? 0 : Double(covered) / Double(clips)
    }

    func testTwoHourMeeting() async throws {
        guard environment["VOICE_INTEGRATION"] == "1" else {
            throw XCTSkip("Set VOICE_INTEGRATION=1 to run tests that use a real model")
        }
        let hours = environment["VOICE_LONG_HOURS"].flatMap(Double.init) ?? 2
        let wanted = environment["VOICE_LONG_MODEL"] ?? "small"
        let variant = wanted == "turbo" ? .turbo : WhisperVariant.named(wanted) ?? .small
        let fixture = try makeFixture(hours: hours)

        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("voice-long-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = AppPaths(root: root)
        let folder = try paths.ensure(paths.recordingsDir("long"))
        for name in ["mic.caf", "system.caf"] {
            try FileManager.default.copyItem(
                at: fixture.appendingPathComponent(name),
                to: folder.appendingPathComponent(name)
            )
        }
        let database = try AppDatabase.inMemory()
        let start = Date()
        try MeetingStore(database: database).create(Meeting(
            id: "long",
            title: "Long meeting",
            startedAt: start.addingTimeInterval(-hours * 3600),
            endedAt: start,
            micPath: "Recordings/long/mic.caf",
            systemPath: "Recordings/long/system.caf",
            status: .transcribing
        ))

        let cachePaths = AppPaths(root: cache)
        let models = ModelManager(paths: cachePaths)
        if !models.isDownloaded(variant) {
            try await models.download(variant)
        }
        let transcriber = WhisperKitTranscriber(models: models, variant: variant, paths: cachePaths)
        let processor = MeetingProcessor(paths: paths, database: database, transcriber: transcriber)

        let peak = Locked(MemoryFootprint.current())
        let sampler = Task {
            while !Task.isCancelled {
                let now = MemoryFootprint.current()
                peak.withLock { $0 = max($0, now) }
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
        }
        let status = try await processor.process("long")
        sampler.cancel()
        let wallSeconds = Date().timeIntervalSince(start)
        XCTAssertEqual(status, .ready)

        let segments = try TranscriptStore(database: database).segments(meetingID: "long")
        let reader = AudioTrackReader()
        let totalMs = Int(hours * 3_600_000)
        let micCoverage = coverage(
            segments.filter { $0.speaker == TranscriptSegment.you },
            firstMs: 0,
            clipMs: try reader.durationMs(of: Fixture.meetingA.url),
            totalMs: totalMs
        )
        let systemCoverage = coverage(
            segments.filter { $0.speaker == TranscriptSegment.others },
            firstMs: Self.systemDelayMs,
            clipMs: try reader.durationMs(of: Fixture.meetingB.url),
            totalMs: totalMs
        )
        let peakMB = Double(peak.withLock { $0 }) / 1_048_576
        print(String(
            format: "LONG MEETING model=%@ hours=%.2f wall=%.0fs realtime=%.1fx peak=%.0fMB "
                + "segments=%d micCoverage=%.3f systemCoverage=%.3f",
            variant.name, hours, wallSeconds, hours * 3600 / wallSeconds, peakMB,
            segments.count, micCoverage, systemCoverage
        ))
        XCTAssertGreaterThan(micCoverage, 0.9)
        XCTAssertGreaterThan(systemCoverage, 0.9)
    }
}
