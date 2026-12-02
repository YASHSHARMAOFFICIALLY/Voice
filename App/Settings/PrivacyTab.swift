import SwiftUI
import VoiceCore

struct PrivacyTab: View {
    @AppStorage(SettingsKeys.crashReportsEnabled) private var crashReports = false
    @AppStorage(SettingsKeys.dictationHistoryEnabled) private var historyEnabled = true
    // Read so that the list below is rebuilt when these change in another tab.
    @AppStorage(SettingsKeys.useCloudAI) private var useCloud = false
    @AppStorage(SettingsKeys.cloudAIProvider) private var provider = LLMProvider.anthropic.rawValue
    @AppStorage(SettingsKeys.cloudForMeetingNotes) private var forNotes = true
    @AppStorage(SettingsKeys.cloudForDictation) private var forDictation = true

    private var summary: PrivacySummary {
        var cloud = CloudAISettings(
            isEnabled: useCloud,
            provider: LLMProvider(rawValue: provider) ?? .anthropic
        )
        cloud.forMeetingNotes = forNotes
        cloud.forDictation = forDictation
        return PrivacySummary(cloud: cloud, crashReports: crashReports)
    }

    var body: some View {
        Form {
            Section {
                Toggle("Send crash reports", isOn: $crashReports)
                if CrashReporting.dsn == nil {
                    Text("This build has no crash-report address, so nothing is sent either way.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Toggle("Keep dictation history", isOn: $historyEnabled)
                Text("Turning history off also deletes the dictations saved so far.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("What leaves my Mac") {
                ForEach(summary.leaves) { item in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title)
                        Text(item.detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Section("What stays on my Mac") {
                ForEach(summary.stays, id: \.self) { item in
                    Label(item, systemImage: "lock")
                }
            }
        }
        .formStyle(.grouped)
        .onChange(of: crashReports) { _, _ in
            CrashReporting.apply()
        }
        .onChange(of: historyEnabled) { _, isOn in
            guard !isOn else {
                return
            }
            do {
                try AppServices.shared.dictations?.deleteAll()
            } catch {
                Log.storage.error("History not cleared: \(error.localizedDescription, privacy: .public)")
            }
        }
    }
}
