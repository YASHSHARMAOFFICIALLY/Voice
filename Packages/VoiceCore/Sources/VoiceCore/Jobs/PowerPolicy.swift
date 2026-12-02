import Foundation

public enum LiveTranscriptionDecision: Equatable, Sendable {
    case runNow
    /// Skip live chunks; the whole meeting is transcribed after it ends.
    case deferUntilMeetingEnds
}

/// What the power policy looks at.
public struct PowerState: Equatable, Sendable {
    public var isOnBattery: Bool
    public var isLowPowerMode: Bool
    public var thermalState: ProcessInfo.ThermalState

    public init(
        isOnBattery: Bool,
        isLowPowerMode: Bool = false,
        thermalState: ProcessInfo.ThermalState = .nominal
    ) {
        self.isOnBattery = isOnBattery
        self.isLowPowerMode = isLowPowerMode
        self.thermalState = thermalState
    }

    /// The Mac's state right now.
    public static var current: PowerState {
        PowerState(
            isOnBattery: !PowerSource.isOnACPower,
            isLowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
            thermalState: ProcessInfo.processInfo.thermalState
        )
    }
}

/// Decides whether live transcription may run during a recording. Nothing is lost by deferring:
/// the audio is always recorded and transcribed when the meeting ends.
public enum PowerPolicy {
    /// - Parameter liveOnBattery: the "Transcribe live on battery" setting.
    public static func liveTranscription(
        _ state: PowerState,
        liveOnBattery: Bool
    ) -> LiveTranscriptionDecision {
        // A hot Mac defers whatever the power source or the setting.
        if state.thermalState == .serious || state.thermalState == .critical {
            return .deferUntilMeetingEnds
        }
        // The user asked macOS to save energy.
        if state.isLowPowerMode {
            return .deferUntilMeetingEnds
        }
        if state.isOnBattery, !liveOnBattery {
            return .deferUntilMeetingEnds
        }
        return .runNow
    }

    public static func liveTranscriptionNow(
        _ defaults: UserDefaults = .standard
    ) -> LiveTranscriptionDecision {
        let liveOnBattery = defaults.object(forKey: SettingsKeys.transcribeLiveOnBattery) as? Bool ?? true
        return liveTranscription(.current, liveOnBattery: liveOnBattery)
    }
}
