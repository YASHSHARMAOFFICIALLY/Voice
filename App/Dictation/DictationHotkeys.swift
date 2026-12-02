import KeyboardShortcuts
import VoiceCore

extension KeyboardShortcuts.Name {
    /// The user-recordable dictation shortcut. Default: ⌃⌥Space.
    static let dictate = Self("dictate", default: .init(.space, modifiers: [.control, .option]))
}

/// Feeds the combo shortcut into the dictation flow.
@MainActor
enum DictationHotkeys {
    static func install() {
        DictationController.shared.prepare()
        // Right ⌥ held alone is the default trigger; the combo below always works as well.
        ModifierHoldMonitor.shared.start()
        KeyboardShortcuts.onKeyDown(for: .dictate) {
            DictationController.shared.keyDown()
        }
        KeyboardShortcuts.onKeyUp(for: .dictate) {
            DictationController.shared.keyUp()
        }
    }
}
