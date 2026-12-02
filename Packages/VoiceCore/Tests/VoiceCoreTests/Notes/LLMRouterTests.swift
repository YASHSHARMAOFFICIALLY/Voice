import XCTest
@testable import VoiceCore

final class LLMRouterTests: XCTestCase {
    private let keys: [LLMProvider: String] = [.anthropic: "sk-ant-test", .openai: "sk-test"]

    private func route(
        enabled: Bool,
        provider: LLMProvider = .anthropic,
        keys: [LLMProvider: String],
        local: Bool = true
    ) -> LLMRouter.Route {
        LLMRouter.route(
            settings: CloudAISettings(isEnabled: enabled, provider: provider),
            apiKey: { keys[$0] },
            localAvailable: local
        )
    }

    private func route(
        _ settings: CloudAISettings,
        _ apiKey: (LLMProvider) -> String?,
        local: Bool,
        _ feature: LLMFeature
    ) -> LLMRouter.Route {
        LLMRouter.route(
            settings: settings,
            apiKey: apiKey,
            localAvailable: local,
            feature: feature,
            tier: .free
        )
    }

    func testTheRouterIgnoresCloudOnTheFreeTier() {
        let settings = CloudAISettings(isEnabled: true, provider: .anthropic)
        let keys = keys
        let read = Locked(0)
        let apiKey: (LLMProvider) -> String? = { provider in
            read.withLock { $0 += 1 }
            return keys[provider]
        }
        for feature in LLMFeature.allCases {
            XCTAssertEqual(
                route(settings, apiKey, local: true, feature),
                .local
            )
            XCTAssertEqual(
                route(settings, apiKey, local: false, feature),
                .unavailable
            )
        }
        // The key is not even read on free.
        XCTAssertEqual(read.withLock { $0 }, 0)
        XCTAssertEqual(
            LLMRouter.route(settings: settings, apiKey: apiKey, localAvailable: true, tier: .pro),
            .cloud(.anthropic, apiKey: "sk-ant-test")
        )
    }

    func testTheRouterBuildsNoCloudClientOnTheFreeTier() {
        let built = Locked(0)
        let keys = keys
        let router = LLMRouter(
            settings: { CloudAISettings(isEnabled: true, provider: .openai) },
            apiKey: { keys[$0] },
            localClient: { FakeLLMClient(["local"]) },
            cloudClient: { _, _, _ in
                built.withLock { $0 += 1 }
                return FakeLLMClient(["cloud"])
            },
            tier: { .free }
        )
        XCTAssertEqual(router.notesLLM()?.provider, "local")
        XCTAssertEqual(router.notesLLM(for: .dictation)?.provider, "local")
        XCTAssertEqual(built.withLock { $0 }, 0)
    }

    func testLocalIsTheDefault() {
        XCTAssertEqual(CloudAISettings(), CloudAISettings(isEnabled: false, provider: .anthropic))
        XCTAssertEqual(route(enabled: false, keys: [:]), .local)
    }

    func testCloudIsNeverChosenWhenDisabledEvenIfAKeyExists() {
        for provider in [LLMProvider.anthropic, .openai] {
            XCTAssertEqual(route(enabled: false, provider: provider, keys: keys), .local)
            XCTAssertEqual(route(enabled: false, provider: provider, keys: keys, local: false), .unavailable)
        }
    }

    func testTheKeychainIsNotReadWhileCloudIsDisabled() {
        var lookups = 0
        let result = LLMRouter.route(
            settings: CloudAISettings(isEnabled: false, provider: .openai),
            apiKey: { _ in
                lookups += 1
                return "sk-test"
            },
            localAvailable: true
        )
        XCTAssertEqual(result, .local)
        XCTAssertEqual(lookups, 0)
    }

    func testLocalIsChosenWhenCloudIsEnabledButTheKeyIsMissing() {
        XCTAssertEqual(route(enabled: true, keys: [:]), .local)
        XCTAssertEqual(route(enabled: true, keys: [.anthropic: "  \n"]), .local)
        // A key for the other provider does not count.
        XCTAssertEqual(route(enabled: true, provider: .anthropic, keys: [.openai: "sk-test"]), .local)
        XCTAssertEqual(route(enabled: true, keys: [:], local: false), .unavailable)
    }

    func testCloudIsChosenWhenEnabledAndTheKeyExists() {
        XCTAssertEqual(route(enabled: true, keys: keys), .cloud(.anthropic, apiKey: "sk-ant-test"))
        let openAI = route(enabled: true, provider: .openai, keys: keys)
        XCTAssertEqual(openAI, .cloud(.openai, apiKey: "sk-test"))
        XCTAssertEqual(route(enabled: true, keys: keys, local: false).provider, .anthropic)
    }

    func testLocalCanNeverBeTheCloudProvider() {
        XCTAssertEqual(CloudAISettings(isEnabled: true, provider: .local).provider, .anthropic)
        XCTAssertEqual(route(enabled: true, provider: .local, keys: [:]), .local)
    }

    func testSettingsLoadFromDefaults() throws {
        let suite = "voice-router-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(CloudAISettings.load(defaults), CloudAISettings())
        defaults.set(true, forKey: CloudAISettings.enabledKey)
        defaults.set("openai", forKey: CloudAISettings.providerKey)
        XCTAssertEqual(CloudAISettings.load(defaults), CloudAISettings(isEnabled: true, provider: .openai))
    }

    func testNotesLLMCarriesTheProviderAndBudget() throws {
        let local = FakeLLMClient([])
        let cloud = FakeLLMClient([])
        func router(enabled: Bool, hasLocal: Bool = true) -> LLMRouter {
            LLMRouter(
                settings: { CloudAISettings(isEnabled: enabled, provider: .openai) },
                apiKey: { [keys] in keys[$0] },
                localClient: { hasLocal ? local : nil },
                cloudClient: { _, _, _ in cloud }
            )
        }
        let onDevice = try XCTUnwrap(router(enabled: false).notesLLM())
        XCTAssertEqual(onDevice.provider, "local")
        XCTAssertEqual(onDevice.maxChunkTokens, 2500)
        XCTAssertTrue(onDevice.client as AnyObject === local)
        let remote = try XCTUnwrap(router(enabled: true).notesLLM())
        XCTAssertEqual(remote.provider, "openai")
        XCTAssertEqual(remote.maxChunkTokens, 6000)
        XCTAssertTrue(remote.client as AnyObject === cloud)
        XCTAssertNil(router(enabled: false, hasLocal: false).notesLLM())
    }

    func testDisclosureText() {
        XCTAssertEqual(LLMProvider.local.disclosure, "Processed on this Mac")
        XCTAssertEqual(LLMProvider.anthropic.disclosure, "Sent to Anthropic (your key)")
        XCTAssertEqual(LLMProvider.openai.disclosure, "Sent to OpenAI (your key)")
        XCTAssertEqual(LLMProvider.disclosure(forStored: "anthropic"), "Sent to Anthropic (your key)")
        XCTAssertNil(LLMProvider.disclosure(forStored: nil))
        XCTAssertNil(LLMProvider.disclosure(forStored: "something-else"))
    }

    func testCloudIsChosenPerFeature() {
        var settings = CloudAISettings(isEnabled: true, provider: .anthropic)
        settings.forDictation = false
        let key: (LLMProvider) -> String? = { _ in "key" }

        XCTAssertEqual(
            LLMRouter.route(settings: settings, apiKey: key, localAvailable: true, feature: .meetingNotes),
            .cloud(.anthropic, apiKey: "key")
        )
        XCTAssertEqual(
            LLMRouter.route(settings: settings, apiKey: key, localAvailable: true, feature: .dictation),
            .local
        )
        settings.isEnabled = false
        XCTAssertFalse(settings.allows(.meetingNotes))
    }

    func testModelPerProviderAndFeature() throws {
        var settings = CloudAISettings(isEnabled: true, provider: .anthropic)
        XCTAssertEqual(settings.model(for: .meetingNotes), AnthropicClient.defaultNotesModel)
        XCTAssertEqual(settings.model(for: .dictation), AnthropicClient.defaultRewriteModel)
        settings.provider = .openai
        XCTAssertEqual(settings.model(for: .dictation), OpenAIClient.defaultModel)

        let name = "voice.test.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set("  custom-model ", forKey: SettingsKeys.anthropicModel)
        defaults.set("", forKey: SettingsKeys.openAIModel)
        defaults.set(false, forKey: SettingsKeys.cloudForMeetingNotes)
        let loaded = CloudAISettings.load(defaults)
        XCTAssertEqual(loaded.anthropicNotesModel, "custom-model")
        XCTAssertEqual(loaded.openAIModel, OpenAIClient.defaultModel)
        XCTAssertFalse(loaded.forMeetingNotes)
        XCTAssertTrue(loaded.forDictation)
    }

    func testTheRouterPassesTheFeatureModelToTheCloudClient() throws {
        let seen = Locked<[String]>([])
        let router = LLMRouter(
            settings: { CloudAISettings(isEnabled: true, provider: .anthropic) },
            apiKey: { _ in "key" },
            localClient: { nil },
            cloudClient: { _, _, model in
                seen.withLock { $0.append(model) }
                return nil
            }
        )
        _ = router.notesLLM()
        _ = router.notesLLM(for: .dictation)
        XCTAssertEqual(
            seen.withLock { $0 },
            [AnthropicClient.defaultNotesModel, AnthropicClient.defaultRewriteModel]
        )
    }
}
