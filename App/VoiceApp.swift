import SwiftUI
import VoiceCore

@main
struct VoiceApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra("Voice", systemImage: "waveform") {
            MenuBarView()
        }
        Window("Voice", id: WindowID.main) {
            MainWindowView()
        }
        Settings {
            Text("Settings")
                .frame(width: 420, height: 240)
        }
    }
}

enum WindowID {
    static let main = "main"
}
