import SwiftUI
import VoiceCore

struct MenuBarView: View {
    @ObservedObject var onboarding: OnboardingModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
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
        SettingsLink {
            Text("Settings…")
        }
        .keyboardShortcut(",")
        #if DEBUG
        DebugMenu()
        #endif
        Divider()
        Button("Quit") {
            NSApplication.shared.terminate(nil)
        }
        .keyboardShortcut("q")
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
    @Environment(\.openWindow) private var openWindow

    private let menuTracking = NotificationCenter.default.publisher(
        for: NSMenu.didBeginTrackingNotification
    )
    private let poll = Timer.publish(every: 5, on: .main, in: .common).autoconnect()

    var body: some View {
        Image(systemName: needsAttention ? "exclamationmark.triangle.fill" : "waveform")
            .accessibilityLabel(needsAttention ? "Voice, microphone permission needed" : "Voice")
            .onAppear(perform: showOnboardingOnFirstRun)
            .onReceive(menuTracking) { _ in
                onboarding.refresh()
            }
            .onReceive(poll) { _ in
                onboarding.refresh()
            }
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
