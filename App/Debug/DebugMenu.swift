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
            Button(isTestingLLM ? "Running LLM…" : "LLM smoke test") {
                runLLMSmokeTest()
            }
            .disabled(isTestingLLM)
        }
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
#endif
