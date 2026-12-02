import SwiftUI
import VoiceCore

/// The cloud API keys. They live in the Keychain only: never in UserDefaults or the log.
enum CloudKeys {
    private static func name(_ provider: LLMProvider) -> String {
        provider.rawValue + "APIKey"
    }

    static func key(for provider: LLMProvider) -> String? {
        try? KeychainStore.standard.get(name(provider))
    }

    static func save(_ key: String, for provider: LLMProvider) throws {
        try KeychainStore.standard.set(key, for: name(provider))
    }

    static func remove(for provider: LLMProvider) throws {
        try KeychainStore.standard.delete(name(provider))
    }
}

struct AIProvidersTab: View {
    @AppStorage(SettingsKeys.useCloudAI) private var useCloud = false
    @AppStorage(SettingsKeys.cloudAIProvider) private var providerName = LLMProvider.anthropic.rawValue
    @AppStorage(SettingsKeys.anthropicModel) private var anthropicNotes = AnthropicClient.defaultNotesModel
    @AppStorage(SettingsKeys.anthropicRewriteModel)
    private var anthropicRewrite = AnthropicClient.defaultRewriteModel
    @AppStorage(SettingsKeys.openAIModel) private var openAIModel = OpenAIClient.defaultModel
    @AppStorage(SettingsKeys.cloudForMeetingNotes) private var forNotes = true
    @AppStorage(SettingsKeys.cloudForDictation) private var forDictation = true

    @State private var confirmEnable = false
    @State private var typedKey = ""
    @State private var hasKey = false
    @State private var testResult: String?
    @State private var isTesting = false

    private var provider: LLMProvider {
        LLMProvider(rawValue: providerName) ?? .anthropic
    }

    var body: some View {
        Form {
            Section {
                Toggle("Use cloud AI", isOn: Binding(
                    get: { useCloud },
                    set: { isOn in
                        if isOn, !FeatureGate.allows(.cloudAI, tier: Licensing.tier) {
                            PaywallWindow.show(.cloudAI)
                        } else if isOn {
                            confirmEnable = true
                        } else {
                            useCloud = false
                        }
                    }
                ))
                if useCloud, Licensing.tier == .free {
                    Text("Free plan: cloud AI is not used. Notes are written on this Mac.")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                Text("Off: notes and rewrites are written on this Mac and nothing is sent anywhere.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if useCloud {
                providerSection
                Section("Use cloud AI for") {
                    Toggle("Meeting notes", isOn: $forNotes)
                    Toggle("Dictation rewrites (Email, Bullets)", isOn: $forDictation)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear(perform: reloadKey)
        .onChange(of: providerName) { _, _ in
            reloadKey()
        }
        .alert("Send transcripts to a cloud provider?", isPresented: $confirmEnable) {
            Button("Cancel", role: .cancel) {}
            Button("Turn On") {
                useCloud = true
            }
        } message: {
            Text(
                "With cloud AI on, the text of your transcripts and dictations is sent to the provider "
                    + "you choose, using your own API key. Audio is never sent."
            )
        }
    }

    private var providerSection: some View {
        Section("Provider") {
            Picker("Provider", selection: $providerName) {
                Text("Anthropic").tag(LLMProvider.anthropic.rawValue)
                Text("OpenAI").tag(LLMProvider.openai.rawValue)
            }
            if hasKey {
                LabeledContent("API key") {
                    HStack {
                        Text("•••• saved")
                        Button("Remove", role: .destructive, action: removeKey)
                    }
                }
            } else {
                HStack {
                    SecureField("API key", text: $typedKey)
                        .onSubmit(saveKey)
                    Button("Save", action: saveKey)
                        .disabled(typedKey.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            if provider == .anthropic {
                TextField("Model for meeting notes", text: $anthropicNotes)
                TextField("Model for dictation rewrites", text: $anthropicRewrite)
            } else {
                TextField("Model", text: $openAIModel)
            }
            HStack {
                Button("Test Connection", action: testConnection)
                    .disabled(!hasKey || isTesting)
                if isTesting {
                    ProgressView()
                        .controlSize(.small)
                }
                if let testResult {
                    Text(testResult)
                        .font(.callout)
                }
            }
        }
    }

    private func reloadKey() {
        hasKey = CloudKeys.key(for: provider)?.isEmpty == false
        typedKey = ""
        testResult = nil
    }

    private func saveKey() {
        let key = typedKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            return
        }
        do {
            try CloudKeys.save(key, for: provider)
        } catch {
            testResult = "The key could not be saved to the Keychain."
        }
        reloadKey()
    }

    private func removeKey() {
        try? CloudKeys.remove(for: provider)
        reloadKey()
    }

    private func testConnection() {
        guard let key = CloudKeys.key(for: provider) else {
            return
        }
        let model = CloudAISettings.load().model(for: .meetingNotes)
        guard let client = LLMRouter.defaultCloudClient(provider, key, model) else {
            return
        }
        isTesting = true
        testResult = nil
        Task {
            do {
                let request = LLMRequest(system: "Reply with the word OK.", user: "Ping", maxTokens: 16)
                _ = try await client.complete(request)
                testResult = "Connected."
            } catch LLMError.auth {
                testResult = "Invalid key"
            } catch {
                testResult = error.localizedDescription
            }
            isTesting = false
        }
    }
}
