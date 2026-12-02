import Foundation

/// Every `UserDefaults` key the app uses, with its default. Secrets are never stored here: API keys
/// and the license key live in the Keychain.
public enum SettingsKeys {
    // MARK: General
    public static let dictationSounds = "dictationSounds"
    public static let showLiveNotesWhenRecording = "showLiveNotesWhenRecording"

    // MARK: Onboarding
    public static let hasCompletedOnboarding = "hasCompletedOnboarding"
    public static let hasStartedOnboarding = "hasStartedOnboarding"

    // MARK: Dictation
    /// `DictationHotkeyStyle`: Right ⌥ held alone, or only the recorded combo.
    public static let dictationHotkeyStyle = "dictationHotkeyStyle"
    /// `DictationTrigger`: hold or toggle.
    public static let dictationTrigger = "dictationTrigger"
    /// `DictationMode`.
    public static let dictationMode = "dictationMode"

    // MARK: Models
    public static let whisperVariant = "whisperVariant"
    public static let llmVariant = "llmVariant"
    public static let keepModelWarmMinutes = "keepModelWarmMinutes"
    public static let experimentalDiarization = "experimentalDiarization"

    // MARK: Language
    /// A Whisper language code, or `auto`.
    public static let transcriptionLanguage = "transcriptionLanguage"
    /// `[String]`: names and jargon.
    public static let vocabularyTerms = "vocabularyTerms"
    /// `[String: String]`: heard → write.
    public static let vocabularyReplacements = "vocabularyReplacements"

    // MARK: Storage
    public static let dataRootPath = "dataRootPath"
    /// Audio older than this many days is deleted. 0 means never.
    public static let audioRetentionDays = "audioRetentionDays"

    // MARK: AI providers
    public static let useCloudAI = "useCloudAI"
    public static let cloudAIProvider = "cloudAIProvider"
    public static let anthropicModel = "anthropicModel"
    public static let anthropicRewriteModel = "anthropicRewriteModel"
    public static let openAIModel = "openAIModel"
    public static let cloudForMeetingNotes = "cloudForMeetingNotes"
    public static let cloudForDictation = "cloudForDictation"

    // MARK: Recording
    public static let promptOnCallDetected = "promptOnCallDetected"
    public static let autoStopWhenCallEnds = "autoStopWhenCallEnds"
    /// `[String]`: bundle IDs of call apps that must not prompt.
    public static let disabledCallApps = "disabledCallApps"
    /// CoreAudio device UID. Empty means the system default input.
    public static let inputDeviceUID = "inputDeviceUID"
    public static let showConsentReminder = "showConsentReminder"
    public static let transcribeLiveOnBattery = "transcribeLiveOnBattery"

    // MARK: Privacy
    public static let crashReportsEnabled = "crashReportsEnabled"
    public static let dictationHistoryEnabled = "dictationHistoryEnabled"

    // MARK: License
    /// When Dodo Payments last confirmed the license (seconds since 1970). The key itself is in
    /// the Keychain.
    public static let licenseLastValidated = "licenseLastValidated"
    /// True after Dodo Payments said the key is no longer valid.
    public static let licenseRejected = "licenseRejected"
    /// A random ID for this install, part of the activation name shown in the Dodo dashboard.
    public static let licenseInstallID = "licenseInstallID"

    /// Defaults for keys whose default is not false, zero or empty.
    public static let defaults: [String: Any] = [
        showLiveNotesWhenRecording: true,
        dictationHotkeyStyle: "rightOption",
        dictationTrigger: "hold",
        dictationMode: "clean",
        keepModelWarmMinutes: 15,
        transcriptionLanguage: "auto",
        cloudAIProvider: "anthropic",
        cloudForMeetingNotes: true,
        cloudForDictation: true,
        promptOnCallDetected: true,
        autoStopWhenCallEnds: true,
        showConsentReminder: true,
        transcribeLiveOnBattery: true,
        dictationHistoryEnabled: true
    ]

    /// Call once at launch, before anything reads a setting.
    public static func registerDefaults(_ defaults: UserDefaults = .standard) {
        defaults.register(defaults: Self.defaults)
    }
}
