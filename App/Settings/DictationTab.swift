import KeyboardShortcuts
import SwiftUI
import VoiceCore

struct DictationTab: View {
    @AppStorage(SettingsKeys.dictationHotkeyStyle)
    private var style = DictationHotkeyStyle.rightOption.rawValue
    @AppStorage(SettingsKeys.dictationTrigger) private var trigger = DictationTrigger.hold.rawValue
    @AppStorage(SettingsKeys.dictationMode) private var mode = DictationMode.clean.rawValue

    var body: some View {
        Form {
            Section("Dictation key") {
                Picker("Start dictation with", selection: $style) {
                    ForEach(DictationHotkeyStyle.allCases) { style in
                        Text(style.title).tag(style.rawValue)
                    }
                }
                KeyboardShortcuts.Recorder("Shortcut", name: .dictate)
                Text("The shortcut always works. Right ⌥ alone needs Accessibility.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Picker("Mode", selection: $trigger) {
                    Text("Hold to talk").tag(DictationTrigger.hold.rawValue)
                    Text("Press to start, press to stop").tag(DictationTrigger.toggle.rawValue)
                }
            }
            Section("Text") {
                Picker("Default rewrite mode", selection: DictationModeGate.gated($mode)) {
                    ForEach(DictationMode.allCases, id: \.rawValue) { mode in
                        Text(mode.title).tag(mode.rawValue)
                    }
                }
            }
            Section("Meetings") {
                KeyboardShortcuts.Recorder("Start or stop recording", name: .toggleMeetingRecording)
            }
        }
        .formStyle(.grouped)
    }
}
