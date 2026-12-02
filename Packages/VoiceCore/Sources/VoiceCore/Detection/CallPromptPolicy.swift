import Foundation

/// What the app does when a call starts or ends. Recording never starts from here: the only
/// outcomes are showing a prompt, removing it, or stopping a recording that is already running.
public enum CallPromptAction: Equatable, Sendable {
    case none
    /// Offer to record the call. The user must click "Record".
    case prompt(KnownApp)
    case dismissPrompt
    case stopRecording
}

public struct CallPromptSettings: Equatable, Sendable {
    public static let promptKey = SettingsKeys.promptOnCallDetected
    public static let autoStopKey = SettingsKeys.autoStopWhenCallEnds

    public var promptOnCall: Bool
    public var autoStop: Bool
    /// Bundle IDs of the known apps the user does not want prompts for.
    public var disabledApps: Set<String>

    public init(promptOnCall: Bool = true, autoStop: Bool = true, disabledApps: Set<String> = []) {
        self.promptOnCall = promptOnCall
        self.autoStop = autoStop
        self.disabledApps = disabledApps
    }

    /// Both default to on when nothing is stored.
    public init(defaults: UserDefaults) {
        promptOnCall = defaults.object(forKey: Self.promptKey) as? Bool ?? true
        autoStop = defaults.object(forKey: Self.autoStopKey) as? Bool ?? true
        disabledApps = Set(defaults.stringArray(forKey: SettingsKeys.disabledCallApps) ?? [])
    }
}

public enum CallPromptPolicy {
    /// - Parameters:
    ///   - isRecording: a recording is running now.
    ///   - activeCalls: calls still going on after `event`, from `CallDetector.activeCalls`.
    ///   - promptedApp: the app the current prompt is for, if a prompt is showing.
    public static func action(
        for event: CallEvent,
        isRecording: Bool,
        activeCalls: [KnownApp],
        promptedApp: KnownApp?,
        settings: CallPromptSettings
    ) -> CallPromptAction {
        switch event {
        case .callStarted(let app):
            guard settings.promptOnCall, !settings.disabledApps.contains(app.bundleID),
                  !isRecording, promptedApp == nil else {
                return .none
            }
            return .prompt(app)
        case .callEnded(let app):
            if isRecording {
                // Another call is still going on, so keep recording.
                return settings.autoStop && activeCalls.isEmpty ? .stopRecording : .none
            }
            return promptedApp == app ? .dismissPrompt : .none
        }
    }
}
