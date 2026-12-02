#if DEBUG
import AppKit
import SwiftUI
import VoiceCore

/// Developer-only menu items. Compiled out of Release builds.
struct DebugMenu: View {
    @State private var isRecording = false
    @State private var isTestingLLM = false

    var body: some View {
        Menu("Debug") {
            Button(isRecording ? "Recording 10 s…" : "Record 10 s test") {
                recordTenSeconds()
            }
            .disabled(isRecording)
            Button("Seed 100 fake meetings") {
                DebugSeeder.seed(count: 100)
            }
            Button("Seed 500 fake meetings") {
                DebugSeeder.seed(count: 500)
            }
            Button(isTestingLLM ? "Running LLM…" : "LLM smoke test") {
                runLLMSmokeTest()
            }
            .disabled(isTestingLLM)
            Toggle("Force Pro tier", isOn: Binding(
                get: { Licensing.shared.debugForcePro },
                set: { Licensing.shared.debugForcePro = $0 }
            ))
            Button("Show paywall") {
                PaywallWindow.show(.meetingQuota)
            }
            Button("Crash now") {
                CrashReporting.crashNow()
            }
            Button("Show dictation latency stats") {
                showLatencyStats()
            }
        }
    }

    /// p50 and p90 of key-up → inserted over the stored dictations.
    private func showLatencyStats() {
        let alert = NSAlert()
        alert.messageText = "Dictation latency (key-up → inserted)"
        let stats = try? AppServices.shared.dictations?.latencyStats()
        alert.informativeText = stats?.summary ?? "No dictations measured yet."
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    /// Asks the local model for a five-word greeting and shows the answer, or the error.
    private func runLLMSmokeTest() {
        isTestingLLM = true
        Task {
            let alert = NSAlert()
            do {
                let models = ModelManager(paths: .current())
                let directory = models.llmFolder(models.selectedLLMVariant)
                let client = MLXLLMClient(directory: directory)
                let request = LLMRequest(
                    system: "You are a helpful assistant.",
                    user: "Say hi in 5 words",
                    maxTokens: 40
                )
                alert.messageText = try await client.complete(request)
                await client.unload()
            } catch {
                alert.messageText = "LLM smoke test failed"
                alert.informativeText = error.localizedDescription
            }
            isTestingLLM = false
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }

    private func recordTenSeconds() {
        isRecording = true
        Task {
            await DebugRecorder.recordTenSeconds()
            isRecording = false
        }
    }
}

enum DebugRecorder {
    /// Runs a real `RecordingSession` for 10 s and reveals the recording folder in Finder.
    static func recordTenSeconds() async {
        do {
            let paths = AppPaths.current()
            let store = MeetingStore(database: try AppDatabase(url: paths.databaseURL))
            let permissions = PermissionsService()
            let session = RecordingSession(
                paths: paths,
                store: store,
                mic: MicCapture(),
                system: SystemAudioCapture(),
                screenRecordingGranted: { permissions.status(.screenRecording) == .granted }
            )
            let meetingID = UUID().uuidString
            try await session.start(meetingID: meetingID, title: "Debug 10 s test")
            try await Task.sleep(for: .seconds(10))
            let meeting = try await session.stop()
            Log.audio.notice("Debug recording saved, system track: \(meeting.systemPath != nil)")
            NSWorkspace.shared.activateFileViewerSelecting([paths.recordingsDir(meetingID)])
        } catch {
            Log.audio.error("Debug recording failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}

/// Fills the database with fake meetings, for checking search speed and list scrolling.
enum DebugSeeder {
    private static let topics = [
        "budget", "hiring", "roadmap", "pricing", "onboarding", "security review", "launch plan",
        "customer feedback", "infrastructure", "quarterly goals"
    ]

    static func seed(count: Int) {
        guard let database = AppServices.shared.database else {
            return
        }
        let meetings = MeetingStore(database: database)
        let transcripts = TranscriptStore(database: database)
        let now = Date()
        for index in 0..<count {
            let topic = topics[index % topics.count]
            let start = now.addingTimeInterval(-Double(index) * 9 * 3600 - 1800)
            let id = "seed-\(UUID().uuidString)"
            let segments = (0..<200).map { line in
                TranscriptSegment(
                    speaker: line.isMultiple(of: 2) ? TranscriptSegment.you : TranscriptSegment.others,
                    startMs: line * 9000,
                    endMs: line * 9000 + 8000,
                    text: "Point \(line + 1) about the \(topic): we agreed to follow up next week."
                )
            }
            do {
                try meetings.create(Meeting(
                    id: id,
                    title: "Seeded \(topic) meeting \(index + 1)",
                    startedAt: start,
                    endedAt: start.addingTimeInterval(1800),
                    status: .ready
                ))
                try transcripts.append(segments, meetingID: id)
            } catch {
                Log.storage.error("Seeding failed: \(error.localizedDescription, privacy: .public)")
                return
            }
        }
    }
}
#endif
