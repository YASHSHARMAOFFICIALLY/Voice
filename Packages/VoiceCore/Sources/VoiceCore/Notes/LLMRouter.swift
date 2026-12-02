import Foundation

/// Who writes the notes. The raw value is what `meetings.llmProvider` stores.
public enum LLMProvider: String, CaseIterable, Sendable {
    case local
    case anthropic
    case openai

    public var isCloud: Bool {
        self != .local
    }

    public var displayName: String {
        switch self {
        case .local:
            return "This Mac"
        case .anthropic:
            return "Anthropic"
        case .openai:
            return "OpenAI"
        }
    }

    /// Shown with the notes, so the user always knows where the transcript went.
    public var disclosure: String {
        isCloud ? "Sent to \(displayName) (your key)" : "Processed on this Mac"
    }

    /// The disclosure for a stored `llmProvider` value; nil when there are no notes or the value
    /// is unknown.
    public static func disclosure(forStored value: String?) -> String? {
        value.flatMap(LLMProvider.init(rawValue:))?.disclosure
    }
}

/// What the LLM is asked to do. The user allows cloud AI for each one separately.
public enum LLMFeature: String, CaseIterable, Sendable {
    case meetingNotes
    case dictation
}

/// The user's cloud AI choice. Off unless the user turned it on in Settings.
public struct CloudAISettings: Equatable, Sendable {
    public static let enabledKey = SettingsKeys.useCloudAI
    public static let providerKey = SettingsKeys.cloudAIProvider

    public var isEnabled: Bool
    public var provider: LLMProvider
    public var forMeetingNotes = true
    public var forDictation = true
    public var anthropicNotesModel = AnthropicClient.defaultNotesModel
    public var anthropicRewriteModel = AnthropicClient.defaultRewriteModel
    public var openAIModel = OpenAIClient.defaultModel

    public init(isEnabled: Bool = false, provider: LLMProvider = .anthropic) {
        self.isEnabled = isEnabled
        self.provider = provider.isCloud ? provider : .anthropic
    }

    public static func load(_ defaults: UserDefaults = .standard) -> CloudAISettings {
        let stored = defaults.string(forKey: providerKey).flatMap(LLMProvider.init(rawValue:))
        let isEnabled = defaults.bool(forKey: enabledKey)
        var settings = CloudAISettings(isEnabled: isEnabled, provider: stored ?? .anthropic)
        // A missing key means the default, which is on.
        settings.forMeetingNotes = defaults.object(forKey: SettingsKeys.cloudForMeetingNotes) as? Bool ?? true
        settings.forDictation = defaults.object(forKey: SettingsKeys.cloudForDictation) as? Bool ?? true
        settings.anthropicNotesModel = model(defaults, SettingsKeys.anthropicModel)
            ?? AnthropicClient.defaultNotesModel
        settings.anthropicRewriteModel = model(defaults, SettingsKeys.anthropicRewriteModel)
            ?? AnthropicClient.defaultRewriteModel
        settings.openAIModel = model(defaults, SettingsKeys.openAIModel) ?? OpenAIClient.defaultModel
        return settings
    }

    private static func model(_ defaults: UserDefaults, _ key: String) -> String? {
        let value = defaults.string(forKey: key)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return value?.isEmpty == false ? value : nil
    }

    public func allows(_ feature: LLMFeature) -> Bool {
        guard isEnabled else {
            return false
        }
        switch feature {
        case .meetingNotes:
            return forMeetingNotes
        case .dictation:
            return forDictation
        }
    }

    /// The model ID the chosen provider uses for `feature`.
    public func model(for feature: LLMFeature) -> String {
        switch (provider, feature) {
        case (.openai, _):
            return openAIModel
        case (_, .meetingNotes):
            return anthropicNotesModel
        case (_, .dictation):
            return anthropicRewriteModel
        }
    }
}

/// Decides which LLM a request goes to. Local MLX is the default. A cloud provider is used only
/// when the user enabled it in Settings **and** its API key is in the Keychain; otherwise nothing
/// leaves this Mac.
public struct LLMRouter: Sendable {
    public enum Route: Equatable, Sendable {
        case local
        case cloud(LLMProvider, apiKey: String)
        /// No local model and no usable cloud provider.
        case unavailable

        public var provider: LLMProvider? {
            switch self {
            case .local:
                return .local
            case .cloud(let provider, _):
                return provider
            case .unavailable:
                return nil
            }
        }
    }

    private let settings: @Sendable () -> CloudAISettings
    private let apiKey: @Sendable (LLMProvider) -> String?
    private let localClient: @Sendable () -> LLMClient?
    private let cloudClient: CloudClientFactory
    private let tier: @Sendable () -> Tier

    /// - Parameters:
    ///   - settings: the current cloud AI choice.
    ///   - apiKey: the provider's key from the Keychain, nil when none is stored.
    ///   - localClient: the MLX client, nil while no local model is downloaded.
    ///   - cloudClient: builds the client for a cloud provider, key and model ID.
    ///   - tier: the license tier. Cloud AI is Pro only; on free the cloud settings are ignored.
    public init(
        settings: @escaping @Sendable () -> CloudAISettings = { CloudAISettings.load() },
        apiKey: @escaping @Sendable (LLMProvider) -> String?,
        localClient: @escaping @Sendable () -> LLMClient?,
        cloudClient: @escaping CloudClientFactory = LLMRouter.defaultCloudClient,
        tier: @escaping @Sendable () -> Tier = { .pro }
    ) {
        self.tier = tier
        self.settings = settings
        self.apiKey = apiKey
        self.localClient = localClient
        self.cloudClient = cloudClient
    }

    /// Builds the client for a cloud provider, API key and model ID.
    public typealias CloudClientFactory = @Sendable (LLMProvider, String, String) -> LLMClient?

    public static let defaultCloudClient: CloudClientFactory = { provider, key, model in
        switch provider {
        case .anthropic:
            return AnthropicClient(apiKey: key, model: model)
        case .openai:
            return OpenAIClient(apiKey: key, model: model)
        case .local:
            return nil
        }
    }

    /// The decision alone. The Keychain is not read at all while cloud AI is disabled or the tier
    /// is free.
    public static func route(
        settings: CloudAISettings,
        apiKey: (LLMProvider) -> String?,
        localAvailable: Bool,
        feature: LLMFeature = .meetingNotes,
        tier: Tier = .pro
    ) -> Route {
        if FeatureGate.allows(.cloudAI, tier: tier), settings.allows(feature), settings.provider.isCloud,
           let key = apiKey(settings.provider)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !key.isEmpty {
            return .cloud(settings.provider, apiKey: key)
        }
        return localAvailable ? .local : .unavailable
    }

    /// The LLM for meeting notes right now, or nil when none is available.
    public func notesLLM(for feature: LLMFeature = .meetingNotes) -> NotesLLM? {
        let local = localClient()
        let settings = settings()
        let route = Self.route(
            settings: settings,
            apiKey: apiKey,
            localAvailable: local != nil,
            feature: feature,
            tier: tier()
        )
        switch route {
        case .cloud(let provider, let key):
            guard let client = cloudClient(provider, key, settings.model(for: feature)) else {
                return nil
            }
            return NotesLLM(
                client: client,
                provider: provider.rawValue,
                maxChunkTokens: TranscriptChunker.cloudMaxTokens
            )
        case .local:
            return local.map {
                NotesLLM(
                    client: $0,
                    provider: LLMProvider.local.rawValue,
                    maxChunkTokens: TranscriptChunker.localMaxTokens
                )
            }
        case .unavailable:
            return nil
        }
    }
}
