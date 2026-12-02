import SwiftUI
import VoiceCore

@main
struct VoiceApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var onboarding = OnboardingModel()

    var body: some Scene {
        MenuBarExtra {
            MenuBarView(onboarding: onboarding)
        } label: {
            MenuBarLabel(onboarding: onboarding)
        }
        Window("Voice", id: WindowID.main) {
            MainWindowView()
        }
        Window("Welcome to Voice", id: WindowID.onboarding) {
            OnboardingWindow(model: onboarding)
        }
        .windowResizability(.contentSize)
        Settings {
            Text("Settings")
                .frame(width: 420, height: 240)
        }
    }
}

enum WindowID {
    static let main = "main"
    static let onboarding = "onboarding"
}
