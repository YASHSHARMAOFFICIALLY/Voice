import SwiftUI
import VoiceCore

/// The Settings window (⌘,). Each tab lives in its own file.
struct SettingsView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case general, recording, dictation, models, language, storage, aiProviders, privacy, license

        var id: String { rawValue }

        var title: String {
            switch self {
            case .general: "General"
            case .recording: "Recording"
            case .dictation: "Dictation"
            case .models: "Models"
            case .language: "Language"
            case .storage: "Storage"
            case .aiProviders: "AI Providers"
            case .privacy: "Privacy"
            case .license: "License"
            }
        }

        var symbol: String {
            switch self {
            case .general: "gearshape"
            case .recording: "record.circle"
            case .dictation: "keyboard"
            case .models: "cpu"
            case .language: "globe"
            case .storage: "internaldrive"
            case .aiProviders: "cloud"
            case .privacy: "hand.raised"
            case .license: "key"
            }
        }
    }

    @State private var selection = Tab.general

    var body: some View {
        TabView(selection: $selection) {
            ForEach(Tab.allCases) { tab in
                content(tab)
                    .padding(20)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .tabItem {
                        Label(tab.title, systemImage: tab.symbol)
                    }
                    .tag(tab)
            }
        }
        .frame(width: 640, height: 460)
    }

    @ViewBuilder
    private func content(_ tab: Tab) -> some View {
        switch tab {
        case .general:
            GeneralTab()
        case .recording:
            RecordingTab()
        case .dictation:
            DictationTab()
        case .models:
            ModelsTab()
        case .language:
            LanguageTab()
        case .storage:
            StorageTab()
        case .aiProviders:
            AIProvidersTab()
        case .privacy:
            PrivacyTab()
        default:
            SettingsPlaceholder(title: tab.title)
        }
    }
}

/// Shown by a tab whose controls are not built yet.
struct SettingsPlaceholder: View {
    let title: String

    var body: some View {
        Text("\(title) settings are not available yet.")
            .foregroundStyle(.secondary)
    }
}
