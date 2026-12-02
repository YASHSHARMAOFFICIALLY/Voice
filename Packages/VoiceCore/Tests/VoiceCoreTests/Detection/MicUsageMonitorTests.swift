import XCTest
@testable import VoiceCore

private final class FakeUsageSource: MicUsageSource, @unchecked Sendable {
    var bundleIDs: Set<String> = []
    func bundleIDsUsingInput() -> Set<String> {
        bundleIDs
    }
}

private final class Samples: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [Set<String>] = []
    var values: [Set<String>] {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }
    func add(_ value: Set<String>) {
        lock.lock()
        stored.append(value)
        lock.unlock()
    }
}

final class MicUsageMonitorTests: XCTestCase {
    func testExcludesThisApp() {
        let source = FakeUsageSource()
        source.bundleIDs = ["com.example.voice", "us.zoom.xos"]
        let monitor = MicUsageMonitor(source: source, ownBundleID: "com.example.voice")
        XCTAssertEqual(monitor.current(), ["us.zoom.xos"])
        source.bundleIDs = ["com.example.voice"]
        XCTAssertEqual(monitor.current(), [])
    }

    func testReportsEverySample() async throws {
        let source = FakeUsageSource()
        source.bundleIDs = ["us.zoom.xos"]
        let monitor = MicUsageMonitor(source: source, ownBundleID: nil, interval: 0.02)
        let samples = Samples()
        monitor.start { bundleIDs, _ in
            samples.add(bundleIDs)
        }
        try await Task.sleep(for: .milliseconds(150))
        monitor.stop()
        XCTAssertGreaterThanOrEqual(samples.values.count, 2)
        XCTAssertEqual(Set(samples.values), [["us.zoom.xos"]])
        try await Task.sleep(for: .milliseconds(60))
        let countAfterStop = samples.values.count
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(samples.values.count, countAfterStop)
    }

    func testCoreAudioSourceDoesNotCrashAndListsProcesses() throws {
        // The real property is read here. Whatever uses the mic on this machine, the call must return.
        _ = CoreAudioMicUsageSource().bundleIDsUsingInput()
        let processes = try XCTUnwrap(CoreAudioMicUsageSource.processObjects(), "macOS 14 lists processes")
        for process in processes {
            _ = CoreAudioMicUsageSource.isRunningInput(process)
            _ = CoreAudioMicUsageSource.bundleID(of: process)
        }
    }
}
