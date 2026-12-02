import SwiftUI
import VoiceCore

struct MenuBarView: View {
    @ObservedObject var onboarding: OnboardingModel
    @ObservedObject var meeting: MeetingController
    @ObservedObject private var notesPanel = LiveNotesPanel.shared
    @ObservedObject private var callPrompt = CallPromptController.shared
    @ObservedObject private var updater = Updater.shared
    @AppStorage(DictationMode.defaultsKey) private var dictationMode = DictationMode.clean.rawValue
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        recordingControls
        Divider()
        Button("Paste Last Dictation") {
            DictationController.shared.pasteLast()
        }
        Picker("Dictation Mode", selection: DictationModeGate.gated($dictationMode)) {
            ForEach(DictationMode.allCases, id: \.rawValue) { mode in
                Text(mode.title).tag(mode.rawValue)
            }
        }
        Divider()
        if onboarding.status(.microphone) != .granted {
            Button("Fix permissions") {
                showOnboarding()
            }
            Divider()
        }
        Button("Open Voice") {
            openWindow(id: WindowID.main)
        }
        Button("Permissions…") {
            showOnboarding()
        }
        Button("Settings…") {
            // An accessory app is not frontmost, so bring the window forward explicitly.
            openSettings()
            NSApp.activate(ignoringOtherApps: true)
        }
        .keyboardShortcut(",")
        Button("Check for Updates…") {
            NSApp.activate(ignoringOtherApps: true)
            updater.checkForUpdates()
        }
        .disabled(!updater.canCheckForUpdates)
        Button("About Voice") {
            // Shows CFBundleShortVersionString and CFBundleVersion from project.yml.
            NSApp.activate(ignoringOtherApps: true)
            NSApp.orderFrontStandardAboutPanel(nil)
        }
        #if DEBUG
        DebugMenu()
        #endif
        Divider()
        Button("Quit") {
            NSApplication.shared.terminate(nil)
        }
        .keyboardShortcut("q")
    }

    @ViewBuilder private var recordingControls: some View {
        switch meeting.state {
        case .recording:
            Text("Recording \(meeting.elapsedText)" + (meeting.sourceApp.map { " · \($0)" } ?? ""))
            Button("Stop Recording") {
                meeting.stop()
            }
            Button(notesPanel.isVisible ? "Hide Live Notes" : "Show Live Notes") {
                notesPanel.toggle(meeting: meeting)
            }
        case .processing:
            Text("Transcribing…")
            callPromptItems
            startButton
        case .idle:
            callPromptItems
            startButton
        }
        if let error = meeting.lastError {
            Text(error)
        }
    }

    @ViewBuilder private var callPromptItems: some View {
        if let app = callPrompt.promptedApp {
            Text("\(app.displayName) detected")
            Button("Record This Call") {
                callPrompt.recordPromptedCall()
            }
        }
    }

    private var startButton: some View {
        Button("Start Recording") {
            meeting.start()
        }
        .disabled(onboarding.status(.microphone) != .granted)
    }

    private func showOnboarding() {
        onboarding.restart()
        openWindow(id: WindowID.onboarding)
        NSApp.activate(ignoringOtherApps: true)
    }
}

/// The menu bar icon. Shows a warning badge while the microphone is not granted, and opens
/// onboarding on first launch.
struct MenuBarLabel: View {
    @ObservedObject var onboarding: OnboardingModel
    @ObservedObject var meeting: MeetingController
    @Environment(\.openWindow) private var openWindow

    private let menuTracking = NotificationCenter.default.publisher(
        for: NSMenu.didBeginTrackingNotification
    )
    private let poll = Timer.publish(every: 5, on: .main, in: .common).autoconnect()

    var body: some View {
        icon
            .accessibilityLabel(accessibilityText)
            .onAppear(perform: showOnboardingOnFirstRun)
            .onReceive(menuTracking) { _ in
                onboarding.refresh()
            }
            .onReceive(poll) { _ in
                onboarding.refresh()
            }
    }

    @ViewBuilder private var icon: some View {
        if meeting.isRecording {
            Image(systemName: "record.circle.fill")
                .symbolRenderingMode(.palette)
                .foregroundStyle(.red)
        } else {
            Image(systemName: needsAttention ? "exclamationmark.triangle.fill" : "waveform")
        }
    }

    private var accessibilityText: String {
        if meeting.isRecording {
            return "Voice, recording"
        }
        return needsAttention ? "Voice, microphone permission needed" : "Voice"
    }

    private var needsAttention: Bool {
        onboarding.status(.microphone) != .granted
    }

    private func showOnboardingOnFirstRun() {
        guard !OnboardingModel.hasCompleted else {
            return
        }
        openWindow(id: WindowID.onboarding)
        NSApp.activate(ignoringOtherApps: true)
    }
}
