import XCTest
@testable import VoiceCore

final class PrivacySummaryTests: XCTestCase {
    private func titles(_ summary: PrivacySummary) -> [String] {
        summary.leaves.map(\.title)
    }

    func testByDefaultNoTranscriptOrDictationLeaves() {
        let summary = PrivacySummary()
        XCTAssertEqual(titles(summary), [
            "Model downloads → Hugging Face",
            "Update checks → the Voice website",
            "License checks → Dodo Payments"
        ])
        XCTAssertTrue(summary.stays.contains("Meeting transcripts, notes and summaries"))
        XCTAssertTrue(summary.stays.contains("Everything you dictate"))
    }

    func testCloudAIAddsWhatIsSentAndToWhom() {
        let summary = PrivacySummary(cloud: CloudAISettings(isEnabled: true, provider: .openai))
        XCTAssertEqual(Array(titles(summary).prefix(2)), [
            "Meeting transcripts and your notes → OpenAI",
            "Dictated text in Email and Bullets modes → OpenAI"
        ])
        XCTAssertFalse(summary.stays.contains("Meeting transcripts, notes and summaries"))
        XCTAssertFalse(summary.stays.contains("Everything you dictate"))
        XCTAssertTrue(summary.stays.contains("Audio recordings (microphone and system audio)"))
    }

    func testPerFeatureChoicesAreReflected() {
        var cloud = CloudAISettings(isEnabled: true, provider: .anthropic)
        cloud.forDictation = false
        let summary = PrivacySummary(cloud: cloud)
        XCTAssertTrue(titles(summary).contains("Meeting transcripts and your notes → Anthropic"))
        XCTAssertFalse(titles(summary).contains { $0.hasPrefix("Dictated text") })
        XCTAssertTrue(summary.stays.contains("Everything you dictate"))
    }

    func testCrashReportsAreListedOnlyWhenOptedIn() {
        XCTAssertFalse(titles(PrivacySummary()).contains { $0.hasPrefix("Crash reports") })
        XCTAssertTrue(titles(PrivacySummary(crashReports: true)).contains { $0.hasPrefix("Crash reports") })
    }

    func testLoadReadsTheSettings() throws {
        let name = "voice.test.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertEqual(PrivacySummary.load(defaults), PrivacySummary())
        defaults.set(true, forKey: SettingsKeys.useCloudAI)
        defaults.set(true, forKey: SettingsKeys.crashReportsEnabled)
        let loaded = PrivacySummary.load(defaults)
        XCTAssertTrue(loaded.cloud.isEnabled)
        XCTAssertTrue(loaded.crashReports)
    }
}
