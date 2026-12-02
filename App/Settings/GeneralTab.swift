import ServiceManagement
import SwiftUI
import VoiceCore

struct GeneralTab: View {
    @AppStorage(SettingsKeys.dictationSounds) private var sounds = false
    @AppStorage(SettingsKeys.showLiveNotesWhenRecording) private var showLiveNotes = true
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?
    @ObservedObject private var updater = Updater.shared

    var body: some View {
        Form {
            Toggle("Launch Voice at login", isOn: Binding(
                get: { launchAtLogin },
                set: setLaunchAtLogin
            ))
            if let loginError {
                Text(loginError)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
            Toggle("Play a sound when dictation starts and stops", isOn: $sounds)
            Toggle("Show live notes panel when recording", isOn: $showLiveNotes)
            Toggle("Automatically check for updates", isOn: Binding(
                get: { updater.automaticallyChecks },
                set: { updater.automaticallyChecks = $0 }
            ))
            .disabled(!updater.isConfigured)
            if !updater.isConfigured {
                Text("This build has no update key, so it cannot update itself.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .onAppear {
            // The user may have changed it in System Settings → Login Items.
            launchAtLogin = SMAppService.mainApp.status == .enabled
        }
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            loginError = nil
        } catch {
            loginError = "Could not change the login item: \(error.localizedDescription)"
            Log.app.error("Login item change failed: \(error.localizedDescription, privacy: .public)")
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }
}
