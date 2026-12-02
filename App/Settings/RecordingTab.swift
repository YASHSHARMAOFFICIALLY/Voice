import SwiftUI
import UserNotifications
import VoiceCore

/// A notification, when a recording starts, that the other people should be told.
enum ConsentReminder {
    static let notificationID = "voice.consent-reminder"

    static func showIfEnabled(_ defaults: UserDefaults = .standard) {
        guard defaults.object(forKey: SettingsKeys.showConsentReminder) as? Bool ?? true else {
            return
        }
        let content = UNMutableNotificationContent()
        content.title = "Recording started"
        content.body = "Let everyone on the call know they are being recorded."
        let request = UNNotificationRequest(identifier: notificationID, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { error in
            if let error {
                Log.app.error("Consent reminder failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }
}

struct RecordingTab: View {
    @AppStorage(SettingsKeys.promptOnCallDetected) private var promptOnCall = true
    @AppStorage(SettingsKeys.autoStopWhenCallEnds) private var autoStop = true
    @AppStorage(SettingsKeys.showConsentReminder) private var consentReminder = true
    @AppStorage(SettingsKeys.transcribeLiveOnBattery) private var liveOnBattery = true
    @AppStorage(SettingsKeys.inputDeviceUID) private var inputDeviceUID = ""
    @State private var disabledApps = Set(
        UserDefaults.standard.stringArray(forKey: SettingsKeys.disabledCallApps) ?? []
    )
    @State private var devices: [AudioInputDevice] = []

    /// Browsers share one row; each call app has its own.
    private var callApps: [KnownApp] {
        KnownApps.all.filter { !$0.isBrowser }.sorted { $0.displayName < $1.displayName }
    }

    private var browserIDs: [String] {
        KnownApps.all.filter(\.isBrowser).map(\.bundleID)
    }

    var body: some View {
        Form {
            Section("Microphone") {
                Picker("Input device", selection: $inputDeviceUID) {
                    Text("System default").tag("")
                    ForEach(devices) { device in
                        Text(device.name).tag(device.uid)
                    }
                    if !inputDeviceUID.isEmpty, !devices.contains(where: { $0.uid == inputDeviceUID }) {
                        Text("Not connected (using system default)").tag(inputDeviceUID)
                    }
                }
                Text("Applies to the next recording or dictation.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Calls") {
                Toggle("Offer to record when a call starts", isOn: $promptOnCall)
                Toggle("Stop recording when the call ends", isOn: $autoStop)
                Toggle("Show consent reminder when recording starts", isOn: $consentReminder)
            }
            Section("Live transcription") {
                Toggle("Transcribe live on battery", isOn: $liveOnBattery)
                Text("In Low Power Mode, or when the Mac is hot, the transcript waits until the end.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if promptOnCall {
                Section("Offer to record calls in") {
                    ForEach(callApps, id: \.bundleID) { app in
                        Toggle(app.displayName, isOn: binding(for: [app.bundleID]))
                    }
                    Toggle("Browsers (Meet and other web calls)", isOn: binding(for: browserIDs))
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            devices = AudioDevices.inputDevices()
        }
    }

    private func binding(for bundleIDs: [String]) -> Binding<Bool> {
        Binding(
            get: { disabledApps.isDisjoint(with: bundleIDs) },
            set: { isOn in
                if isOn {
                    disabledApps.subtract(bundleIDs)
                } else {
                    disabledApps.formUnion(bundleIDs)
                }
                UserDefaults.standard.set(disabledApps.sorted(), forKey: SettingsKeys.disabledCallApps)
            }
        )
    }
}
