import SwiftUI
import VoiceCore

@main
struct VoiceApp: App {
    var body: some Scene {
        MenuBarExtra("Voice", systemImage: "waveform") {
            Text("Voice \(VoiceCore.version)")
            Button("Quit") {
                NSApplication.shared.terminate(nil)
            }
        }
    }
}
