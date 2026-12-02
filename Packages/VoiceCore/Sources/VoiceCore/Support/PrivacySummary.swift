import Foundation

/// The plain-language "What leaves my Mac" list, built from the current settings.
public struct PrivacySummary: Equatable, Sendable {
    public struct Item: Equatable, Identifiable, Sendable {
        public let title: String
        public let detail: String

        public var id: String { title }
    }

    public var cloud: CloudAISettings
    public var crashReports: Bool

    public init(cloud: CloudAISettings = CloudAISettings(), crashReports: Bool = false) {
        self.cloud = cloud
        self.crashReports = crashReports
    }

    public static func load(_ defaults: UserDefaults = .standard) -> PrivacySummary {
        PrivacySummary(
            cloud: CloudAISettings.load(defaults),
            crashReports: defaults.bool(forKey: SettingsKeys.crashReportsEnabled)
        )
    }

    /// What is sent, and to whom. Never empty: model downloads and update checks always apply.
    public var leaves: [Item] {
        var items: [Item] = []
        let provider = cloud.provider.displayName
        if cloud.allows(.meetingNotes) {
            items.append(Item(
                title: "Meeting transcripts and your notes → \(provider)",
                detail: "Sent as text with your own API key when notes are written. Audio is not sent."
            ))
        }
        if cloud.allows(.dictation) {
            items.append(Item(
                title: "Dictated text in Email and Bullets modes → \(provider)",
                detail: "Sent as text with your own API key to be rewritten. Raw and Clean modes stay local."
            ))
        }
        if crashReports {
            items.append(Item(
                title: "Crash reports → the Voice developers",
                detail: "Stack traces and the app and macOS versions. No audio, transcripts or notes."
            ))
        }
        items.append(Item(
            title: "Model downloads → Hugging Face",
            detail: "The name of the model being downloaded. Nothing about you or your meetings."
        ))
        items.append(Item(
            title: "Update checks → the Voice website",
            detail: "The app version, to see whether a newer one exists."
        ))
        items.append(Item(
            title: "License checks → Dodo Payments",
            detail: "Your license key and this Mac's activation ID, only once you enter a license."
        ))
        return items
    }

    /// What stays on this Mac under the current settings.
    public var stays: [String] {
        var items = ["Audio recordings (microphone and system audio)", "Speech-to-text (Whisper runs here)"]
        if !cloud.allows(.meetingNotes) {
            items.append("Meeting transcripts, notes and summaries")
        }
        if !cloud.allows(.dictation) {
            items.append("Everything you dictate")
        }
        items.append("Search, history and exports")
        return items
    }
}
