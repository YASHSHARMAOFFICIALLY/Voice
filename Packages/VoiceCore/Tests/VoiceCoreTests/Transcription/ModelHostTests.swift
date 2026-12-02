import XCTest
@testable import VoiceCore

/// A clock whose sleepers wake only when the test advances time.
final class FakeClock: SleepClock, @unchecked Sendable {
    private struct Sleeper {
        let deadline: TimeInterval
        let continuation: CheckedContinuation<Void, Error>
    }

    private let lock = NSLock()
    private var now: TimeInterval = 0
    private var sleepers: [Int: Sleeper] = [:]
    private var nextID = 0

    var sleeperCount: Int {
        lock.withLock { sleepers.count }
    }

    func sleep(seconds: TimeInterval) async throws {
        let id = lock.withLock { () -> Int in
            nextID += 1
            return nextID
        }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                let cancelled = lock.withLock { () -> Bool in
                    if Task.isCancelled {
                        return true
                    }
                    sleepers[id] = Sleeper(deadline: now + seconds, continuation: continuation)
                    return false
                }
                if cancelled {
                    continuation.resume(throwing: CancellationError())
                }
            }
        } onCancel: {
            let sleeper = lock.withLock { sleepers.removeValue(forKey: id) }
            sleeper?.continuation.resume(throwing: CancellationError())
        }
    }

    func advance(by seconds: TimeInterval) {
        let due = lock.withLock { () -> [Sleeper] in
            now += seconds
            let ids = sleepers.filter { $0.value.deadline <= now }.map(\.key)
            return ids.compactMap { sleepers.removeValue(forKey: $0) }
        }
        due.forEach { $0.continuation.resume() }
    }
}

final class FakeHostedModel: HostedModel, @unchecked Sendable {
    let name: String
    let events: Locked<[String]>
    var loadDelayNs: UInt64 = 20_000_000
    var failLoads = Locked(0)
    /// When set, `transcribe` waits here until the test resumes it.
    let gate = Locked<CheckedContinuation<Void, Never>?>(nil)
    var holdTranscription = false

    init(name: String = "model", events: Locked<[String]> = Locked([])) {
        self.name = name
        self.events = events
    }

    func load() async throws {
        try? await Task.sleep(nanoseconds: loadDelayNs)
        let fail = failLoads.withLock { count -> Bool in
            guard count > 0 else {
                return false
            }
            count -= 1
            return true
        }
        if fail {
            throw WhisperKitTranscriberError.modelNotDownloaded(name)
        }
        events.withLock { $0.append("load \(name)") }
    }

    func unload() async {
        events.withLock { $0.append("unload \(name)") }
    }

    func transcribe(fileURL: URL, options: TranscriptionOptions) async throws -> [RawSegment] {
        try await transcribe(samples: [], options: options)
    }

    func transcribe(samples: [Float], options: TranscriptionOptions) async throws -> [RawSegment] {
        events.withLock { $0.append("transcribe \(name)") }
        if holdTranscription {
            await withCheckedContinuation { continuation in
                gate.withLock { $0 = continuation }
            }
        }
        return [RawSegment(startMs: 0, endMs: 1000, text: name)]
    }

    func finishTranscription() {
        gate.withLock { continuation in
            continuation?.resume()
            continuation = nil
        }
    }
}

final class ModelHostTests: XCTestCase {
    private let clock = FakeClock()
    private let model = FakeHostedModel()

    private func makeHost(timeout: TimeInterval = 900) -> ModelHost {
        ModelHost(source: { [model] in (model.name, model) }, idleTimeout: { timeout }, clock: clock)
    }

    private func events() -> [String] {
        model.events.withLock { $0 }
    }

    /// Waits until `condition` holds; background tasks need a moment to reach their next await.
    private func waitFor(
        _ what: String,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ condition: () async -> Bool
    ) async {
        for _ in 0..<400 {
            if await condition() {
                return
            }
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTFail("timed out waiting for \(what)", file: file, line: line)
    }

    func testNothingLoadsUntilFirstUse() async throws {
        let host = makeHost()
        let loaded = await host.isLoaded
        XCTAssertFalse(loaded)
        XCTAssertEqual(events(), [])
        _ = try await host.transcribe(samples: [0], options: .init())
        XCTAssertEqual(events(), ["load model", "transcribe model"])
    }

    func testConcurrentRequestsLoadOnce() async throws {
        let host = makeHost()
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<8 {
                group.addTask {
                    _ = try await host.transcribe(samples: [0], options: .init())
                }
            }
            try await group.waitForAll()
        }
        XCTAssertEqual(events().filter { $0 == "load model" }.count, 1)
        XCTAssertEqual(events().filter { $0 == "transcribe model" }.count, 8)
        let loads = await host.loadCount
        XCTAssertEqual(loads, 1)
    }

    func testUnloadsAfterIdleAndReloadsOnNextUse() async throws {
        let host = makeHost(timeout: 900)
        _ = try await host.transcribe(samples: [0], options: .init())
        await waitFor("the idle timer") { clock.sleeperCount == 1 }

        clock.advance(by: 899)
        try await Task.sleep(nanoseconds: 30_000_000)
        var loaded = await host.isLoaded
        XCTAssertTrue(loaded, "still warm just before the timeout")

        clock.advance(by: 1)
        await waitFor("the idle unload") { await !host.isLoaded }
        await host.settle()
        XCTAssertEqual(events(), ["load model", "transcribe model", "unload model"])

        _ = try await host.transcribe(samples: [0], options: .init())
        loaded = await host.isLoaded
        XCTAssertTrue(loaded)
        XCTAssertEqual(events().suffix(2), ["load model", "transcribe model"])
        let loads = await host.loadCount
        XCTAssertEqual(loads, 2)
    }

    func testUseRestartsTheIdleTimer() async throws {
        let host = makeHost(timeout: 900)
        _ = try await host.transcribe(samples: [0], options: .init())
        await waitFor("the idle timer") { clock.sleeperCount == 1 }
        clock.advance(by: 600)
        _ = try await host.transcribe(samples: [0], options: .init())
        await waitFor("the new idle timer") { clock.sleeperCount == 1 }
        // 1200 s after the first use, but only 600 s after the second.
        clock.advance(by: 600)
        try await Task.sleep(nanoseconds: 30_000_000)
        let loaded = await host.isLoaded
        XCTAssertTrue(loaded)
        clock.advance(by: 300)
        await waitFor("the idle unload") { await !host.isLoaded }
    }

    func testMemoryPressureUnloadsAnIdleModel() async throws {
        let host = makeHost()
        await host.handleMemoryPressure()
        XCTAssertEqual(events(), [], "nothing to unload yet")

        _ = try await host.transcribe(samples: [0], options: .init())
        await host.handleMemoryPressure()
        await host.settle()
        let loaded = await host.isLoaded
        XCTAssertFalse(loaded)
        XCTAssertEqual(events(), ["load model", "transcribe model", "unload model"])

        _ = try await host.transcribe(samples: [0], options: .init())
        XCTAssertEqual(events().suffix(2), ["load model", "transcribe model"])
    }

    func testMemoryPressureWaitsForWorkInProgress() async throws {
        model.holdTranscription = true
        let host = makeHost()
        let work = Task { try await host.transcribe(samples: [0], options: .init()) }
        await waitFor("the transcription to start") { model.gate.withLock { $0 != nil } }

        await host.handleMemoryPressure()
        var loaded = await host.isLoaded
        XCTAssertTrue(loaded, "never unloaded under a running transcription")
        XCTAssertFalse(events().contains("unload model"))

        model.finishTranscription()
        _ = try await work.value
        await host.settle()
        loaded = await host.isLoaded
        XCTAssertFalse(loaded)
        XCTAssertEqual(events().last, "unload model")
    }

    func testPrewarmLoadsOnACPowerAfterTheDelay() async throws {
        let host = makeHost()
        let prewarm = Task { await host.prewarm(isOnACPower: { true }) }
        await waitFor("the prewarm timer") { clock.sleeperCount == 1 }
        clock.advance(by: 9)
        try await Task.sleep(nanoseconds: 30_000_000)
        XCTAssertEqual(events(), [])
        clock.advance(by: 1)
        await prewarm.value
        XCTAssertEqual(events(), ["load model"])
        // A prewarmed model that is never used is still freed after the idle timeout.
        await waitFor("the idle timer") { clock.sleeperCount == 1 }
        clock.advance(by: 900)
        await waitFor("the idle unload") { await !host.isLoaded }
    }

    func testPrewarmDoesNothingOnBattery() async throws {
        let host = makeHost()
        let prewarm = Task { await host.prewarm(isOnACPower: { false }) }
        await waitFor("the prewarm timer") { clock.sleeperCount == 1 }
        clock.advance(by: 10)
        await prewarm.value
        XCTAssertEqual(events(), [])
    }

    func testAFailedLoadIsRetriedOnTheNextRequest() async throws {
        model.failLoads.withLock { $0 = 1 }
        let host = makeHost()
        do {
            _ = try await host.transcribe(samples: [0], options: .init())
            XCTFail("expected the load to fail")
        } catch {
            XCTAssertEqual(error as? WhisperKitTranscriberError, .modelNotDownloaded("model"))
        }
        var loaded = await host.isLoaded
        XCTAssertFalse(loaded)
        _ = try await host.transcribe(samples: [0], options: .init())
        loaded = await host.isLoaded
        XCTAssertTrue(loaded)
    }

    func testNoDownloadedModelThrows() async {
        let host = ModelHost(source: { nil }, idleTimeout: { 900 }, clock: clock)
        do {
            _ = try await host.transcribe(samples: [0], options: .init())
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? ModelHostError, .noModel)
        }
    }

    func testChoosingAnotherModelUnloadsTheOldOne() async throws {
        let events = Locked<[String]>([])
        let turbo = FakeHostedModel(name: "turbo", events: events)
        let small = FakeHostedModel(name: "small", events: events)
        let selected = Locked("turbo")
        let host = ModelHost(
            source: {
                let name = selected.withLock { $0 }
                return (name, name == "turbo" ? turbo : small)
            },
            idleTimeout: { 900 },
            clock: clock
        )
        _ = try await host.transcribe(samples: [0], options: .init())
        selected.withLock { $0 = "small" }
        let segments = try await host.transcribe(samples: [0], options: .init())

        XCTAssertEqual(segments.map(\.text), ["small"])
        XCTAssertEqual(events.withLock { $0 }, [
            "load turbo", "transcribe turbo", "unload turbo", "load small", "transcribe small"
        ])
    }

    func testIdleTimeoutSetting() throws {
        let name = "voice.test.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertEqual(ModelHost.idleTimeoutSetting(defaults), 60, "never below one minute")
        defaults.set(15, forKey: SettingsKeys.keepModelWarmMinutes)
        XCTAssertEqual(ModelHost.idleTimeoutSetting(defaults), 900)
    }
}
