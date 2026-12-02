import Foundation
import KeyboardShortcuts
import VoiceCore

extension KeyboardShortcuts.Name {
    /// The user-recordable dictation shortcut. Default: ⌃⌥Space.
    static let dictate = Self("dictate", default: .init(.space, modifiers: [.control, .option]))
    /// Starts and stops a meeting recording. Default: ⌃⌥R.
    static let toggleMeetingRecording = Self(
        "toggleMeetingRecording",
        default: .init(.r, modifiers: [.control, .option])
    )
}

/// Which key starts dictation besides the recorded combo, which always works.
enum DictationHotkeyStyle: String, CaseIterable, Identifiable {
    /// Right ⌥ held alone. The default.
    case rightOption
    /// Only the recorded combo.
    case combo

    var id: String { rawValue }

    var title: String {
        switch self {
        case .rightOption: "Hold Right ⌥ alone"
        case .combo: "Shortcut only"
        }
    }

    static var current: DictationHotkeyStyle {
        UserDefaults.standard.string(forKey: SettingsKeys.dictationHotkeyStyle)
            .flatMap(DictationHotkeyStyle.init(rawValue:)) ?? .rightOption
    }
}

/// Feeds the global hotkeys into the dictation flow and the meeting recorder.
@MainActor
enum DictationHotkeys {
    private static var observer: NSObjectProtocol?

    static func install() {
        DictationController.shared.prepare()
        KeyboardShortcuts.onKeyDown(for: .dictate) {
            DictationController.shared.keyDown()
        }
        KeyboardShortcuts.onKeyUp(for: .dictate) {
            DictationController.shared.keyUp()
        }
        KeyboardShortcuts.onKeyUp(for: .toggleMeetingRecording) {
            MeetingController.shared.toggle()
        }
        applyStyle()
        // A change in Settings takes effect at once, without a relaunch.
        observer = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: nil,
            queue: .main
        ) { _ in
            Task { @MainActor in applyStyle() }
        }
    }

    private static func applyStyle() {
        let monitor = ModifierHoldMonitor.shared
        let wantsRightOption = DictationHotkeyStyle.current == .rightOption
        if monitor.rightOptionEnabled != wantsRightOption {
            monitor.rightOptionEnabled = wantsRightOption
        }
        monitor.start()
    }
}
