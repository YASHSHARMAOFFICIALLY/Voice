import SwiftUI
import VoiceCore

/// One onboarding screen for a single permission.
struct PermissionStepView: View {
    let permission: Permission
    @ObservedObject var model: OnboardingModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label(title, systemImage: symbol)
                .font(.title2.bold())
            Text(reason)
                .fixedSize(horizontal: false, vertical: true)
            statusRow
            HStack {
                Button("Grant") {
                    model.grant(permission)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(isGranted)
                Button("Open System Settings") {
                    model.openSettings(permission)
                }
                .buttonStyle(.link)
                if permission == .screenRecording {
                    Button("Quit & Reopen") {
                        model.quitAndReopen()
                    }
                    .help("macOS applies this permission only after Voice restarts.")
                }
            }
        }
    }

    private var isGranted: Bool {
        model.status(permission) == .granted
    }

    private var statusRow: some View {
        HStack(spacing: 6) {
            Image(systemName: isGranted ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(isGranted ? Color.green : Color.secondary)
            Text(isGranted ? "Granted" : statusText)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private var statusText: String {
        model.status(permission) == .denied ? "Not granted — enable it in System Settings" : "Not granted yet"
    }

    private var title: String {
        switch permission {
        case .microphone:
            return "Microphone"
        case .screenRecording:
            return "Screen & System Audio Recording"
        case .accessibility:
            return "Accessibility"
        }
    }

    private var symbol: String {
        switch permission {
        case .microphone:
            return "mic"
        case .screenRecording:
            return "speaker.wave.2"
        case .accessibility:
            return "keyboard"
        }
    }

    private var reason: String {
        switch permission {
        case .microphone:
            return "Voice needs the microphone to hear you in meetings and dictation. "
                + "Audio is transcribed on this Mac and never leaves it."
        case .screenRecording:
            return "Voice uses this permission only to record the sound of your calls, so it can "
                + "transcribe what others say. It never captures your screen, and the audio stays on "
                + "this Mac. After granting, click Quit & Reopen. You can skip this and record the "
                + "microphone only."
        case .accessibility:
            return "Voice needs Accessibility to type dictated text into the app you are using. "
                + "It does not read your screen, and dictated text stays on this Mac. "
                + "You can skip this and paste dictation yourself."
        }
    }
}
