import SwiftUI

@main
struct VoiceApp: App {
    var body: some Scene {
        MenuBarExtra("Voice", systemImage: "waveform") {
            Button("Quit") {
                NSApplication.shared.terminate(nil)
            }
        }
    }
}
